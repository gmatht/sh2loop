/* fb_pipeline_bench.c — where does the one-frame-in-flight rule cost time?
 *
 * The fb0 GPU path submits a frame, waits on its fence and reads it back
 * before the surface can be presented again: one frame in flight. The
 * question this harness answers is whether a staging ring (two frames in
 * flight) would recover measurable time on the batched path, or whether the
 * existing submit -> collect window already covers the CPU work that a ring
 * could hide.
 *
 * Three modes, all at the same scene and frame count:
 *
 *   single  one payload (two blocks) per frame: the batched path as a
 *           program uses it — one submit, one collect per present.
 *   work    the same payload, then ~11 MB of CPU memset before `fb_present`.
 *           That is CPU work the caller could hide under the GPU; if the
 *           submit -> collect window really overlaps, it is free.
 *   split   two payloads (one block each) per frame, so the second submit
 *           meets the first frame still pending. This is the only shape in
 *           which the runtime's collect-before-submit rule fires *within* a
 *           frame.
 *
 * Build and run (from bash-o4; the GPU host is dlopen'd from target/release):
 *
 *   RT=../sh2perl/runtime
 *   cc -D_GNU_SOURCE -I "$RT" -O2 -o /tmp/fb_pipeline_bench \
 *      tools/fb_pipeline_bench.c "$RT/fbdev.c" "$RT/fbwin.c" "$RT/fb_gpu.c" -lm
 *   for m in single work split; do
 *     FBWIN=off SH2_FB_GPU=1 LD_LIBRARY_PATH=$PWD/target/release \
 *       /tmp/fb_pipeline_bench 1280 720 60 $m
 *   done
 *
 * Numbers and the decision they support: bench/results-fb-pipeline-2026-12-03.md.
 * This is a measurement tool, not part of the conformance corpus.
 */
#include "fbdev.h"
#include "fb_gpu.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double now_ms(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec * 1e3 + (double)t.tv_nsec / 1e6;
}

int main(int argc, char **argv)
{
    int W, H, frames, i;
    const char *mode;
    char *buf;
    char both[192];
    double t0, t1;
    const char *blk1 = "0 1 6 1 1 1 0.80 0.70 0.50 0 9\n";
    const char *blk2 = "1 1 5 0.8 0.8 0.8 0.60 0.20 0.20 0 40\n";

    if (argc < 5) {
        fprintf(stderr, "usage: %s W H FRAMES single|work|split\n", argv[0]);
        return 2;
    }
    W = atoi(argv[1]);
    H = atoi(argv[2]);
    frames = atoi(argv[3]);
    mode = argv[4];
    if (W <= 0 || H <= 0 || frames <= 0) {
        fprintf(stderr, "%s: W, H and FRAMES must be positive\n", argv[0]);
        return 2;
    }
    buf = (char *)malloc((size_t)W * (size_t)H * 4u + 1u);
    if (!buf) return 2;
    snprintf(both, sizeof both, "%s%s", blk1, blk2);

    fb_open(W, H);
    fb_frag_view(W, H);
    fb_frag_flags(0, 0);
    fb_set_camera(0.0, 1.6, 2.0, 180.0, 0.0);
    for (i = 0; i < 5; i++) {           /* warm-up, not timed */
        fb_clear_black();
        fb_world(both);
        fb_present();
    }

    t0 = now_ms();
    for (i = 0; i < frames; i++) {
        fb_clear_black();
        if (!strcmp(mode, "split")) {
            fb_world(blk1);
            fb_world(blk2);
        } else {
            fb_world(both);
            /* "work": three passes over a 720p BGRX-sized buffer (~11 MB) —
             * more CPU than the host's convert, all of it after submit. */
            if (!strcmp(mode, "work")) {
                int k;
                for (k = 0; k < 3; k++) memset(buf, 0, (size_t)W * (size_t)H * 4u);
            }
        }
        fb_present();
    }
    t1 = now_ms();

    printf("mode=%-6s %dx%d gpu=%d frames=%d total=%.1fms per_frame=%.3fms reason=%s\n",
           mode, W, H, fb_gpu_active(), frames, t1 - t0, (t1 - t0) / frames,
           fb_gpu_reason());
    return 0;
}
