/* gpu_flush_bench.c — frame-rate measurement of the REAL fb0 GPU flush path.
 *
 * This is not a reimplementation of the runtime: it links the shipped
 * `fb_gpu.c` + `fbdev.c` and drives them exactly as a generated program does,
 * one `_sh_gpu_blocks(payload)` per pass followed by the single
 * `_sh_gpu_flush()` that closes the frame. The flush is the one that dlopens
 * `libbash_o4.so` (SH2_FB_GPU=1, SH2_FB_GPU_LIB=<path>), calls
 * `bash_o4_fb_gpu_begin_frame` on the first site, `..._draw_blocks_text` per
 * site and `..._end_frame_bgrx` once — i.e. the same entry points, argument
 * shapes and order `play.sh`'s game binary reaches through the C runtime.
 *
 * The only thing stubbed is `fbwin_*` (the X window): the flush path itself
 * never calls it (a headless box is a first-class case for the offscreen
 * dispatcher), so the measurement needs no display.
 *
 *   usage: gpu_flush_bench [W] [H] [FRAMES] [CUBES]
 *   env:   SH2_FB_GPU=1 SH2_FB_GPU_PROFILE=1 (for the per-frame batch line)
 *
 * Prints one line: frames, seconds, ms/frame, fps.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <time.h>

#include "fbdev.h"
#include "fb_gpu.h"
#include "fbwin.h"

/* ---- fbwin_* stubs: no X display in this measurement ------------------ */
int fbwin_open(int w, int h) { (void)w; (void)h; return 0; }
int fbwin_open_p(void) { return 0; }
int fbwin_present(const uint32_t *argb, int w, int h) {
    (void)argb; (void)w; (void)h; return 0;
}
int fbwin_key(char *out, int cap) { if (out && cap) out[0] = 0; return 0; }
int fbwin_quit_p(void) { return 0; }

static double now_s(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

/* One world payload in the device's record format
 * ("x y z sx sy sz r g b tx dam" per line), shaped like MIMEcroft's floor +
 * wall cubes: a grid of unit cubes in front of the camera, mixed colours and
 * texture slots. */
static char *build_payload(int cubes, double *out_cam) {
    /* out_cam[3] = yaw in degrees (see main) */
    size_t cap = (size_t)cubes * 128 + 64;
    char *p = (char *)malloc(cap);
    size_t used = 0;
    int i;
    if (!p) return NULL;
    p[0] = 0;
    for (i = 0; i < cubes; i++) {
        char line[128];
        double x = (double)(i % 12) - 6.0;
        double y = 0.5 + (double)((i / 12) % 4) * 0.5;
        double z = 3.0 + (double)(i / 48) * 1.0;
        int tx = i % 8;
        int n = snprintf(line, sizeof line,
                         "%.3f %.3f %.3f 1.000 1.000 1.000 0.55 0.70 0.30 %d 0\n",
                         x, y, z, tx);
        if (n <= 0 || used + (size_t)n + 1 > cap) break;
        memcpy(p + used, line, (size_t)n);
        used += (size_t)n;
        p[used] = 0;
    }
    if (out_cam) { out_cam[0] = 0.0; out_cam[1] = 0.5; out_cam[2] = 2.0; out_cam[3] = 180.0; }
    return p;
}

int main(int argc, char **argv) {
    int w = argc > 1 ? atoi(argv[1]) : 1280;
    int h = argc > 2 ? atoi(argv[2]) : 720;
    int frames = argc > 3 ? atoi(argv[3]) : 300;
    int cubes = argc > 4 ? atoi(argv[4]) : 120;
    int warmup = 5, i;
    char *payload;
    double cam[4] = {0, 0.5, 2.0, 180.0};
    double t0, t1, secs;

    if (w <= 0 || h <= 0 || frames <= 0 || cubes <= 0) {
        fprintf(stderr, "usage: %s [W] [H] [FRAMES] [CUBES]\n", argv[0]);
        return 2;
    }
    if (getenv("SH2_FB_PAYLOAD_FILE")) {
        /* Replay the game's own payload (fb_gpu.c's refusal dump writes it)
         * with the camera it was drawn under, so a parity difference has a
         * fast, deterministic reproduction instead of a 10-second demo. */
        FILE *pf = fopen(getenv("SH2_FB_PAYLOAD_FILE"), "rb");
        long sz;
        if (!pf) { fprintf(stderr, "payload file: cannot open\n"); return 2; }
        fseek(pf, 0, SEEK_END); sz = ftell(pf); fseek(pf, 0, SEEK_SET);
        payload = (char *)malloc((size_t)sz + 1);
        if (!payload || fread(payload, 1, (size_t)sz, pf) != (size_t)sz) {
            fprintf(stderr, "payload file: read failed\n"); return 2;
        }
        payload[sz] = 0;
        fclose(pf);
        if (getenv("SH2_FB_CAM")) sscanf(getenv("SH2_FB_CAM"), "%lf %lf %lf %lf", &cam[0], &cam[1], &cam[2], &cam[3]);
    } else if (getenv("SH2_FB_ONE_CUBE")) {
        double cx=0, cy=0.5, cz=-3;
        sscanf(getenv("SH2_FB_ONE_CUBE"), "%lf %lf %lf", &cx, &cy, &cz);
        payload = (char *)malloc(256);
        snprintf(payload, 256, "%.3f %.3f %.3f 1.000 1.000 1.000 0.55 0.70 0.30 0 0\n", cx, cy, cz);
        cam[0]=0; cam[1]=0.5; cam[2]=0;
        if (getenv("SH2_FB_CAM")) sscanf(getenv("SH2_FB_CAM"), "%lf %lf %lf %lf", &cam[0], &cam[1], &cam[2], &cam[3]);
    } else {
        payload = build_payload(cubes, cam);
        if (getenv("SH2_FB_CAM")) sscanf(getenv("SH2_FB_CAM"), "%lf %lf %lf %lf", &cam[0], &cam[1], &cam[2], &cam[3]);
    }
    if (!payload) { fprintf(stderr, "payload alloc failed\n"); return 1; }

    /* The frame's surface, as fb_open gives the game (RAM mirror here; the
     * device path reads back into it). */
    if (fb_open(w, h) != 0) { fprintf(stderr, "fb_open(%d,%d) failed\n", w, h); return 1; }
    fb_set_camera(cam[0], cam[1], cam[2], cam[3], 0.0);

    /* SH2_FB_CPU_BLOCKS=1 measures the shipped CPU block rasterizer
     * (`fb_blocks`, the fbdev.c one the game uses today) on the SAME
     * payload, so the GPU number has a baseline to be compared against.
     * It needs no host at all, so it runs before the device init. */
    int cpu_only = getenv("SH2_FB_CPU_BLOCKS") && getenv("SH2_FB_CPU_BLOCKS")[0] == '1';

    if (!cpu_only) {
        if (!fb_gpu_try_init(w, h)) {
            fprintf(stderr, "GPU path inactive: %s\n", fb_gpu_reason());
            return 3;
        }
        if (!fb_gpu_active()) {
            fprintf(stderr, "GPU path inactive after init: %s\n", fb_gpu_reason());
            return 3;
        }
    }

    for (i = 0; i < warmup; i++) {
        if (cpu_only) { fb_blocks(payload); continue; }
        if (!_sh_gpu_blocks(payload)) { fprintf(stderr, "blocks refused: %s\n", fb_gpu_reason()); return 4; }
        _sh_gpu_flush();
    }

    t0 = now_s();
    for (i = 0; i < frames; i++) {
        if (cpu_only) { fb_blocks(payload); continue; }
        if (!_sh_gpu_blocks(payload)) { fprintf(stderr, "blocks refused: %s\n", fb_gpu_reason()); return 4; }
        _sh_gpu_flush();
    }
    t1 = now_s();
    secs = t1 - t0;
    if (secs <= 0.0) { fprintf(stderr, "zero measured time\n"); return 1; }
    printf("gpu_flush_bench %dx%d cubes=%d frames=%d secs=%.3f ms/frame=%.2f fps=%.1f\n",
           w, h, cubes, frames, secs, secs * 1000.0 / (double)frames,
           (double)frames / secs);
    /* PROOF THAT GEOMETRY LANDED: a culled payload and a fast one look
     * identical in the timing line. Count non-black pixels in the final
     * surface (the flush's readback writes here in raw mode). */
    {
        int sw = 0, sh = 0;
        const uint32_t *s = fb_surface(&sw, &sh);
        long lit = 0, n = (long)sw * (long)sh;
        for (long k = 0; k < n; k++) if ((s[k] & 0x00FFFFFFu) != 0) lit++;
        printf("  surface lit=%ld/%ld px\n", lit, n);
    }
    if (getenv("SH2_FB_BENCH_PPM")) {
        if (fb_dump_ppm(getenv("SH2_FB_BENCH_PPM")) != 0)
            fprintf(stderr, "ppm dump failed\n");
        else fprintf(stderr, "ppm dumped: %s\n", getenv("SH2_FB_BENCH_PPM"));
    }
    free(payload);
    return 0;
}
