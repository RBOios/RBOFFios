#include "rbo_api.h"
#include "hle.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <pthread/qos.h>
#endif
#include <signal.h>
#include <unistd.h>
#include <fcntl.h>
#include <execinfo.h>

int rbo_run(const char *exe);
extern volatile int g_paused;
void dx_set_key(int dik,int down);
extern void (*g_host_present)(void *ctx,const uint32_t *bgra,int w,int h);
extern uint64_t g_stat_present_us; extern uint64_t g_stat_idle_us; extern CPU cpu;
extern void *g_host_ctx; extern volatile int g_stop_req; extern int g_audio_ring_on;


/* Crash log: on SIGSEGV/SIGBUS/SIGILL/SIGABRT/SIGFPE write rbo_crash.txt into the game folder (signal, fault address, guest EIP, host backtrace),
   then hand the signal back to the system so the normal crash report is still produced. */
extern uint8_t *gmem;
static char crash_path[1100], crash_path2[1100];
static void crash_handler(int sig,siginfo_t *si,void *uc){
    (void)uc;
    for(int pass=0;pass<2;pass++){
    int fd=open(pass?crash_path2:crash_path,O_WRONLY|O_CREAT|O_TRUNC,0644);
    if(fd>=0){
        char b[400]; uint64_t fa=(uint64_t)(uintptr_t)si->si_addr, gm=(uint64_t)(uintptr_t)gmem;
        int n=snprintf(b,sizeof b,"RBO crash: signal=%d code=%d fault_addr=0x%llx\nguest_eip=0x%08x gmem=0x%llx fault_minus_gmem=0x%llx\n",
                       sig,si->si_code,(unsigned long long)fa,(unsigned)cpu.eip,(unsigned long long)gm,(unsigned long long)(fa-gm));
        if(n>0) (void)!write(fd,b,(size_t)(n<(int)sizeof b?n:(int)sizeof b-1));
        void *bt[48]; int cnt=backtrace(bt,48); backtrace_symbols_fd(bt,cnt,fd);
        close(fd);
    }
    }
    signal(sig,SIG_DFL); raise(sig);
}
static void crash_install(const char *root){
    static int done=0; if(done) return; done=1;
    snprintf(crash_path,sizeof crash_path,"%s/rbo_crash.txt",root);
    const char *home=getenv("HOME"); snprintf(crash_path2,sizeof crash_path2,"%s/Documents/rbo_crash.txt",home?home:"/tmp");   /* same folder as rbo_perf.txt (Files app > RBO) */
    struct sigaction sa; memset(&sa,0,sizeof sa); sa.sa_sigaction=crash_handler; sa.sa_flags=SA_SIGINFO|SA_ONSTACK; sigemptyset(&sa.sa_mask);
    int sigs[]={SIGSEGV,SIGBUS,SIGILL,SIGABRT,SIGFPE}; for(unsigned i=0;i<sizeof sigs/sizeof sigs[0];i++) sigaction(sigs[i],&sa,NULL);
}

static pthread_t th; static volatile int running=0; static RboCallbacks cbs; static char exe_path[1024];
static void *thread_main(void *arg){
    (void)arg;
    { static char alt[1<<16]; stack_t ss; ss.ss_sp=alt; ss.ss_size=sizeof alt; ss.ss_flags=0; sigaltstack(&ss,NULL); }   /* lets the crash handler run after a stack overflow */
    int code=rbo_run(exe_path); running=0;
    if(cbs.finished) cbs.finished(cbs.ctx,code);
    return NULL;
}
int rbo_start(const char *root,const char *exe,const RboCallbacks *cb){
    if(running) return -1;
    crash_install(root);
    {   /* emulator messages ([DShow], [Movie], [MessageBoxA]...) go to Documents/rbo_log.txt (Files app > RBO), overwritten on every start */
        static int log_done=0;
        if(!log_done){ const char *home=getenv("HOME"); char lp[1100];
            if(home){ snprintf(lp,sizeof lp,"%s/Documents/rbo_log.txt",home); if(freopen(lp,"w",stderr)){ setvbuf(stderr,NULL,_IONBF,0); log_done=1; } } }
    }
    g_root=strdup(root); snprintf(exe_path,sizeof exe_path,"%s/%s",root,exe);
    if(cb) cbs=*cb; else memset(&cbs,0,sizeof cbs);
    g_host_present=cbs.present?(void(*)(void*,const uint32_t*,int,int))cbs.present:NULL; g_host_ctx=cbs.ctx; g_stop_req=0; g_paused=0; rbo_cheat_reset(); g_audio_ring_on=1;
    running=1;
    pthread_attr_t at; pthread_attr_init(&at); pthread_attr_setstacksize(&at,8u<<20);
#ifdef __APPLE__
    /* run the emulator on the performance cores instead of letting iOS park it on efficiency cores */
    pthread_attr_set_qos_class_np(&at,QOS_CLASS_USER_INTERACTIVE,0);
#endif
    if(pthread_create(&th,&at,thread_main,NULL)!=0){ running=0; return -2; }
    return 0;
}
#include <stdarg.h>
#define EV_MAX 64
static struct { int frame; char text[112]; } ev_q[EV_MAX]; static unsigned ev_h=0, ev_t=0; static pthread_mutex_t ev_mu=PTHREAD_MUTEX_INITIALIZER;
void rbo_event(const char *fmt,...){
    char buf[112]; va_list ap; va_start(ap,fmt); vsnprintf(buf,sizeof buf,fmt,ap); va_end(ap);
    pthread_mutex_lock(&ev_mu);
    if(ev_h-ev_t>=EV_MAX) ev_t++;                              /* full: drop the oldest */
    ev_q[ev_h%EV_MAX].frame=g_frames; memcpy(ev_q[ev_h%EV_MAX].text,buf,sizeof buf); ev_h++;
    pthread_mutex_unlock(&ev_mu);
}
int rbo_get_events(char *out,int n){
    int len=0; if(n<1) return 0; out[0]=0;
    pthread_mutex_lock(&ev_mu);
    while(ev_t!=ev_h){
        int w=snprintf(out+len,(size_t)(n-len),"%sframe=%d %s",len?"\n":"",ev_q[ev_t%EV_MAX].frame,ev_q[ev_t%EV_MAX].text);
        if(w<0||len+w>=n-1) break;                             /* no room: keep the rest for the next call */
        len+=w; ev_t++;
    }
    pthread_mutex_unlock(&ev_mu);
    return len;
}
void rbo_set_paused(int p){ p=p?1:0; { extern int rbo_net_active(void); if(rbo_net_active()) return; }   /* the other device would wait for us: no pausing during a two-device session */
    if(p!=g_paused) rbo_event("일시정지 %s",p?"켬":"끔"); g_paused=p; }
extern volatile float g_vol_master, g_vol_bgm;
void rbo_set_volume(float master,float bgm){ if(master<0)master=0; if(master>1)master=1; if(bgm<0)bgm=0; if(bgm>1)bgm=1; g_vol_master=master; g_vol_bgm=bgm; }
void rbo_stop(void){ g_stop_req=1; }
int rbo_is_running(void){ return running; }
void rbo_set_key(int dik,int down){ dx_set_key(dik,down); }
void rbo_get_stats(int *frames,double *present_ms_total){ if(frames) *frames=g_frames; if(present_ms_total) *present_ms_total=(double)g_stat_present_us/1000.0; }
void rbo_get_stats2(int *frames,double *present_ms_total,double *idle_ms_total,uint64_t *guest_instructions){
    rbo_get_stats(frames,present_ms_total); if(idle_ms_total) *idle_ms_total=(double)g_stat_idle_us/1000.0; if(guest_instructions) *guest_instructions=cpu.icount;
}
int d3d_gpu_report(char *out,int n);
int rbo_get_prof(char *out,int n){ if(!out||n<=0) return 0; out[0]=0; int len=hle_prof_report(out,n,12); if(len<0) len=0; if(len<n-1){ len+=d3d_gpu_report(out+len,n-len); } if(len<n-1){ len+=cpu_prof_report(out+len,n-len); } return len<n?len:n-1; }
