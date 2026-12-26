/* gpu_tris_test.c — minimal test that calls fb_tris through the GPU path.
 * Build: cc -O2 -I../sh2perl/runtime fbdev.c fbwin.c fb_gpu.c -lm -o gpu_tris_test
 * Run: SH2_FB_GPU=1 ./gpu_tris_test
 */
#define _GNU_SOURCE
#include "fbdev.h"
#include "fbwin.h"
#include "fb_gpu.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    int w = 320, h = 240;
    if (argc > 1) {
        sscanf(argv[1], "%dx%d", &w, &h);
    }
    
    printf("=== GPU tris test at %dx%d ===\n", w, h);
    
    /* Open the fb0 device (RAM surface in this environment) */
    if (fb_open(w, h) != 0) {
        fprintf(stderr, "fb_open failed\n");
        return 1;
    }
    
    /* Clear to black */
    fb_clear(0xFF000000u);
    
    /* Build a simple test payload: one flat triangle with red tint */
    char payload[512];
    /* 28 integers per line: x0 y0 s0 u0 v0 w0 x1 y1 s1 u1 v1 w1 x2 y2 s2 u2 v2 w2
       area minx miny maxx maxy  tr tg tb tex dam */
    /* Flat triangle (tex=-1) with red tint (tr=255) covering 100,100 to 200,200 */
    sprintf(payload,
        "100000 100000 1000 500 500 1000 "
        "200000 100000 1000 500 500 1000 "
        "150000 200000 1000 500 500 1000 "
        "5000000 100 100 200 200 "
        "255 0 0 -1 0");
    
    printf("Calling fb_tris with payload (%zu bytes)...\n", strlen(payload));
    int rc = fb_tris(payload);
    printf("fb_tris returned %d\n", rc);
    
    /* Dump the frame as PPM */
    fb_dump_ppm("test_frame.ppm");
    printf("Frame dumped to test_frame.ppm\n");
    
    fb_gpu_shutdown();
    return 0;
}
