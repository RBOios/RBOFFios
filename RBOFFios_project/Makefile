CFLAGS=-O3 -g -Wall -Wno-unused-function -Wno-misleading-indentation -Wno-unused-variable
rboemu: cpu.c hle.c win.c dx.c d3d.c dshow.c plm_impl.c sched.c pe.c hooks.c hooks_mm.h state.c rbo_net.c main.c cpu.h hle.h dxshared.h rbo_net.h
	gcc $(CFLAGS) -o rboemu cpu.c hle.c win.c dx.c d3d.c dshow.c plm_impl.c sched.c pe.c hooks.c state.c rbo_net.c main.c -lm -lz -lpthread

LIBSRC=cpu.c hle.c win.c dx.c d3d.c dshow.c plm_impl.c sched.c pe.c hooks.c state.c rbo_net.c main.c rbo_api.c
librbo.a: $(LIBSRC) cpu.h hle.h dxshared.h rbo_api.h
	mkdir -p build_lib && for f in $(LIBSRC); do gcc $(CFLAGS) -DRBO_LIBRARY -c $$f -o build_lib/$$f.o || exit 1; done
	ar rcs librbo.a build_lib/*.o
test_api: librbo.a test_api.c
	gcc $(CFLAGS) -o test_api test_api.c librbo.a -lm -lz -lpthread
test_hooks: test_hooks.c cpu.c hle.c win.c dx.c d3d.c dshow.c plm_impl.c sched.c pe.c hooks.c hooks_mm.h state.c rbo_net.c main.c cpu.h hle.h dxshared.h
	gcc $(CFLAGS) -Dmain=rboemu_main_unused -c main.c -o main_th.o
	gcc $(CFLAGS) -o test_hooks test_hooks.c cpu.c hle.c win.c dx.c d3d.c dshow.c plm_impl.c sched.c pe.c hooks.c state.c rbo_net.c main_th.o -lm -lz
test_hooks_mm: test_hooks_mm.c cpu.c hle.c win.c dx.c d3d.c dshow.c plm_impl.c sched.c pe.c hooks.c hooks_mm.h state.c rbo_net.c main.c cpu.h hle.h dxshared.h
	gcc $(CFLAGS) -Dmain=rboemu_main_unused -c main.c -o main_th.o
	gcc $(CFLAGS) -ffp-contract=off -o test_hooks_mm test_hooks_mm.c cpu.c hle.c win.c dx.c d3d.c dshow.c plm_impl.c sched.c pe.c hooks.c state.c rbo_net.c main_th.o -lm -lz

test_raster: test_raster.c d3d.c dxshared.h hle.h cpu.h
	gcc -O2 -Wno-unused-function -Wno-misleading-indentation -Wno-unused-variable -o test_raster test_raster.c -lm -Wl,--unresolved-symbols=ignore-all
test_resolve: test_resolve.c hle.c hle.h cpu.h
	gcc -O2 -Wno-unused-function -Wno-misleading-indentation -Wno-unused-variable -o test_resolve test_resolve.c -lm -Wl,--unresolved-symbols=ignore-all
test_gpu: test_gpu.c gpu_stub.c d3d.c gpu_raster.h dxshared.h hle.h cpu.h
	gcc -O2 -DRBO_GPU -Wno-unused-function -Wno-misleading-indentation -Wno-unused-variable -o test_gpu test_gpu.c gpu_stub.c -lm -Wl,--unresolved-symbols=ignore-all
