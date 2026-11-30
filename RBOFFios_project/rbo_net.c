/* Two-device lockstep: see rbo_net.h. */
#include "rbo_net.h"
#include "hle.h"
#include "cpu.h"
#include <pthread.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

void dx_set_key_raw(int dik, int down);
void hle_sleep_us(uint64_t us, int src);
void rbo_event(const char *fmt, ...);
extern volatile int g_stop_req;
extern CPU cpu;

#define RB            256          /* frames kept (the two sides are never more than `delay` frames apart) */
#define PKT_MAGIC     0xB1
#define PKT_INPUT     1            /* magic, 1, u32 frame, u16 mask                      (8 bytes) */
#define PKT_SUMMARY   2            /* magic, 2, u32 frame, u64 summary                   (14 bytes) */
#define SUMMARY_EVERY 30
#define SUM_SLOTS     16
#define WAIT_LIMIT_MS 15000        /* the other device did not answer for this long: treat it as gone */

static volatile int g_on = 0;
static int n_slot, n_delay;
static int n_keymap[2][9], n_local[9];
static RboNetSendFn n_send; static void *n_ctx;

static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  cv = PTHREAD_COND_INITIALIZER;
static uint16_t in_mask[2][RB]; static int32_t in_frame[2][RB];
static volatile uint16_t local_mask = 0;
static int peer_frame_seen, state, desync_frame, lost;
static int peer_ahead_hint;      /* the other device says: "I wait for you on most frames" (it runs ahead of us) */
static unsigned wait_hist;       /* bit per recent frame: did this device wait for the other one */
static uint64_t sum_mine[SUM_SLOTS], sum_peer[SUM_SLOTS]; static int sum_mine_f[SUM_SLOTS], sum_peer_f[SUM_SLOTS];
static uint64_t pace_t0, pace_base;   /* pace_base: the undisturbed 60 fps schedule of this session; catching up never goes beyond it */
/* diagnostics (perf log "넷플레이" line): where the wall time of a frame goes */
static uint64_t dn_wait_us, dn_wait_max, dn_waited, dn_work_us, dn_work_max, dn_sleep_us, dn_frames, dn_exit_us, dn_slow;

void rbo_net_default_keymap(int p, int out[9]) {
    static const int k[2][9] = {
        { 0xC8, 0xD0, 0xCB, 0xCD, 0x1E, 0x1F, 0x20, 0x21, 0x02 },   /* player 1: arrows, A S D F, 1 (pause) */
        { 0x17, 0x25, 0x24, 0x26, 0x2C, 0x2D, 0x2E, 0x2F, 0x03 },   /* player 2: I K J L, Z X C V, 2 (pause) */
    };
    memcpy(out, k[p ? 1 : 0], sizeof k[0]);
}

int rbo_net_configure(int slot, int delay, const int local_scans[9], RboNetSendFn send, void *ctx) {
    if (slot < 0 || slot > 1 || delay < 1 || delay > 60 || !send || !local_scans) return -1;
    pthread_mutex_lock(&mu);
    n_slot = slot; n_delay = delay; n_send = send; n_ctx = ctx;
    for (int p = 0; p < 2; p++) rbo_net_default_keymap(p, n_keymap[p]);
    memcpy(n_local, local_scans, sizeof n_local);
    for (int p = 0; p < 2; p++) for (int i = 0; i < RB; i++) { in_frame[p][i] = -1; in_mask[p][i] = 0; }
    local_mask = 0; peer_frame_seen = 0; peer_ahead_hint = 0; wait_hist = 0; state = 0; desync_frame = 0; lost = 0; pace_t0 = 0;
    for (int i = 0; i < SUM_SLOTS; i++) { sum_mine_f[i] = sum_peer_f[i] = -1; }
    g_on = 1;
    pthread_mutex_unlock(&mu);
    return 0;
}
void rbo_net_shutdown(void) { g_on = 0; pthread_cond_broadcast(&cv); }
int  rbo_net_active(void) { return g_on; }

void rbo_net_get_status(RboNetStatus *s) {
    if (!s) return;
    pthread_mutex_lock(&mu);
    s->active = g_on; s->frame = g_frames; s->peer_frame = peer_frame_seen; s->state = state; s->desync_frame = desync_frame;
    pthread_mutex_unlock(&mu);
}

void rbo_net_disconnect(void) {
    pthread_mutex_lock(&mu);
    if (g_on && !lost) { lost = 1; state = 2; rbo_event("2인 플레이: 상대 기기와 연결이 끊겼어요"); }
    pthread_cond_broadcast(&cv);
    pthread_mutex_unlock(&mu);
}

/* Local controls (touch pad / gamepad) arrive here through rbo_set_key(): they only change this device's input mask. */
int rbo_net_local_key(int dik, int down) {
    if (!g_on) return 0;
    for (int a = 0; a < 9; a++) if (n_local[a] && n_local[a] == dik) {
        if (down) __atomic_fetch_or((uint16_t *)&local_mask, (uint16_t)(1u << a), __ATOMIC_RELAXED);
        else      __atomic_fetch_and((uint16_t *)&local_mask, (uint16_t)~(1u << a), __ATOMIC_RELAXED);
    }
    return 1;
}

static void put32(uint8_t *p, uint32_t v) { for (int i = 0; i < 4; i++) p[i] = (uint8_t)(v >> (8 * i)); }
static uint32_t get32(const uint8_t *p) { return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24); }

static void compare_summary(int i) {      /* caller holds mu */
    if (sum_mine_f[i] >= 0 && sum_mine_f[i] == sum_peer_f[i] && sum_mine[i] != sum_peer[i] && state != 3) {
        state = 3; desync_frame = sum_mine_f[i];
        rbo_event("2인 플레이: 두 기기의 게임 상태가 달라졌어요 (프레임 %d)", desync_frame);
    }
}

void rbo_net_receive(const uint8_t *d, int len) {
    if (!g_on || len < 8 || d[0] != PKT_MAGIC) return;
    pthread_mutex_lock(&mu);
    if (d[1] == PKT_INPUT) {
        int f = (int)get32(d + 2), r = 1 - n_slot;
        in_mask[r][f & (RB - 1)] = (uint16_t)(d[6] | (d[7] << 8)); in_frame[r][f & (RB - 1)] = f;
        if (f > peer_frame_seen) peer_frame_seen = f;
        if (len >= 9) peer_ahead_hint = d[8];
        pthread_cond_broadcast(&cv);
    } else if (d[1] == PKT_SUMMARY && len >= 14) {
        int f = (int)get32(d + 2), i = (f / SUMMARY_EVERY) % SUM_SLOTS; uint64_t h = 0;
        for (int k = 0; k < 8; k++) h |= (uint64_t)d[6 + k] << (8 * k);
        sum_peer[i] = h; sum_peer_f[i] = f; compare_summary(i);
    }
    pthread_mutex_unlock(&mu);
}

/* Cheap summary of the guest's execution state: if the two games ever differ, the instruction counter and registers differ almost at once. */
static uint64_t guest_summary(void) {
    uint64_t h = 1469598103934665603ull;
    h ^= cpu.icount; h *= 1099511628211ull;
    h ^= cpu.eip;    h *= 1099511628211ull;
    for (int i = 0; i < 8; i++) { h ^= cpu.r[i]; h *= 1099511628211ull; }
    return h;
}

static uint64_t now_us_(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return (uint64_t)ts.tv_sec * 1000000ull + ts.tv_nsec / 1000; }

/* Called by the engine once per presented frame (dx.c present(), after g_frames++). Runs on the emulator thread. */
void rbo_net_frame(void) {
    if (!g_on) return;
    const int F = g_frames, D = n_delay, R = 1 - n_slot, ix = F & (RB - 1);
    uint8_t pk[16];
    { uint64_t en = now_us_(); if (dn_exit_us) { uint64_t w = en - dn_exit_us; dn_work_us += w; if (w > dn_work_max) dn_work_max = w; if (w > 20000) dn_slow++; } dn_frames++; }

    /* 1. my input of this moment takes effect at frame F+D: store it and tell the other device */
    uint16_t lm = local_mask;
    pthread_mutex_lock(&mu);
    in_mask[n_slot][(F + D) & (RB - 1)] = lm; in_frame[n_slot][(F + D) & (RB - 1)] = F + D;
    pthread_mutex_unlock(&mu);
    pk[0] = PKT_MAGIC; pk[1] = PKT_INPUT; put32(pk + 2, (uint32_t)(F + D)); pk[6] = (uint8_t)lm; pk[7] = (uint8_t)(lm >> 8);
    { unsigned h = wait_hist & 15u; int c = (int)((h & 1) + ((h >> 1) & 1) + ((h >> 2) & 1) + ((h >> 3) & 1)); pk[8] = (c >= 3) ? 1 : 0; }   /* waited on 3 of the last 4 frames */
    n_send(n_ctx, pk, 9);

    /* 2. both players' input for frame F (the first D frames have none) */
    uint16_t masks[2] = { 0, 0 };
    pthread_mutex_lock(&mu);
    if (F > D) {
        uint64_t t0 = now_us_();
        while (!lost && !g_stop_req && in_frame[R][ix] != F) {
            if (now_us_() - t0 > 300000ull) state = 1;   /* "waiting for the other device" only for a real stall, not for the few ms of an ordinary frame */
            struct timespec ts; clock_gettime(CLOCK_REALTIME, &ts);
            ts.tv_nsec += 50 * 1000000L; if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }
            pthread_cond_timedwait(&cv, &mu, &ts);
            if (!g_on) break;
            if (now_us_() - t0 > (uint64_t)WAIT_LIMIT_MS * 1000) {
                lost = 1; state = 2; rbo_event("2인 플레이: 상대 기기가 %d초 동안 응답하지 않아요", WAIT_LIMIT_MS / 1000);
            }
        }
        if (state == 1) state = 0;
        { uint64_t w = now_us_() - t0; wait_hist = (wait_hist << 1) | (w > 1000 ? 1u : 0u); if (w > 1000) { dn_wait_us += w; dn_waited++; if (w > dn_wait_max) dn_wait_max = w; } }
        if (in_frame[n_slot][ix] == F) masks[n_slot] = in_mask[n_slot][ix];
        if (in_frame[R][ix] == F)      masks[R] = in_mask[R][ix];
    }
    pthread_mutex_unlock(&mu);

    /* 3. feed both players' input to the game */
    for (int p = 0; p < 2; p++) for (int a = 0; a < 9; a++) dx_set_key_raw(n_keymap[p][a], (masks[p] >> a) & 1);

    /* 4. every SUMMARY_EVERY frames: compare the state of the two games */
    if (F % SUMMARY_EVERY == 0) {
        uint64_t h = guest_summary(); int i = (F / SUMMARY_EVERY) % SUM_SLOTS;
        pthread_mutex_lock(&mu); sum_mine[i] = h; sum_mine_f[i] = F; compare_summary(i); pthread_mutex_unlock(&mu);
        pk[0] = PKT_MAGIC; pk[1] = PKT_SUMMARY; put32(pk + 2, (uint32_t)F); for (int k = 0; k < 8; k++) pk[6 + k] = (uint8_t)(h >> (8 * k));
        n_send(n_ctx, pk, 14);
    }

    /* 5. the virtual clock does not wait by itself: hold the game to 60 fps with the real clock */
    uint64_t now = now_us_();
    if (!pace_t0) pace_base = pace_t0 = now - (uint64_t)F * 16667ull;
    /* After a stall on this device (loading, a slow frame) the other device runs ahead by up to `delay` frames and then waits for us on every frame;
       its player sees us late. The frame numbers alone cannot show this (they are too old by the transport delay), so the other device tells us
       when it keeps waiting. While it does, go back to the undisturbed schedule: no sleeping until the lost time is made up, never beyond it. */
    int catching;
    { unsigned h = wait_hist & 15u; int mine = (int)((h & 1) + ((h >> 1) & 1) + ((h >> 2) & 1) + ((h >> 3) & 1));
      /* if we wait for the other device ourselves, neither of us is behind (just a slow link): do not catch up then */
      catching = (peer_ahead_hint && mine <= 1) || (peer_frame_seen - D - F > 2); }
    if (catching && pace_t0 > pace_base) pace_t0 = pace_base;
    uint64_t target = pace_t0 + (uint64_t)F * 16667ull;
    if (now < target) { hle_sleep_us(target - now, 2); dn_sleep_us += target - now; }
    else if (!catching && now > target + 100000ull) pace_t0 = now - (uint64_t)F * 16667ull;   /* far behind (pause, slow stretch): do not rush to catch up */
    dn_exit_us = now_us_();
}

/* One line for the perf log (called once a second by the stats code): the share of the second spent waiting for the other device, frame work time
   (guest + rendering, without waiting/pacing) and frames that took longer than 20 ms of work. */
int rbo_net_diag_report(char *out, int n) {
    static uint64_t p_t, p_wait, p_waited, p_work, p_sleep, p_frames, p_slow;
    if (!g_on || n <= 0) return 0;
    uint64_t t = now_us_(); int len = 0;
    if (p_t && t > p_t) {
        double k = 1e6 / (double)(t - p_t); uint64_t fr = dn_frames - p_frames; if (!fr) fr = 1;
        len = snprintf(out, n, "\n넷플레이: 입력지연 %d프레임 · 상대기다림 %.0fms/s (%llu프레임, 최대 %.0fms) · 프레임작업 평균 %.1fms 최대 %.1fms · 20ms초과 %.0f프레임/s · 페이싱슬립 %.0fms/s",
            n_delay, (double)(dn_wait_us - p_wait) * k / 1000.0, (unsigned long long)(dn_waited - p_waited), dn_wait_max / 1000.0,
            (double)(dn_work_us - p_work) / fr / 1000.0, dn_work_max / 1000.0, (double)(dn_slow - p_slow) * k, (double)(dn_sleep_us - p_sleep) * k / 1000.0);
        dn_wait_max = 0; dn_work_max = 0;
    }
    if (len >= n) len = n - 1;
    p_t = t; p_wait = dn_wait_us; p_waited = dn_waited; p_work = dn_work_us; p_sleep = dn_sleep_us; p_frames = dn_frames; p_slow = dn_slow;
    return len;
}
