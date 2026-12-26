/* Test that checks GPU availability and tris path */
#define _GNU_SOURCE
#include "fbdev.h"
#include "fbwin.h"
#include "fb_gpu.h"
extern int bash_o4_fb_gpu_available(void);
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    int w = 320, h = 240;
    
    printf("=== GPU tris test at %dx%d ===\n", w, h);
    printf("GPU available: %d\n", bash_o4_fb_gpu_available());
    printf("GPU active (before open): %d\n", fb_gpu_active());
    printf("GPU reason: %s\n", fb_gpu_reason()[0] ? fb_gpu_reason() : "(none)");
    
    if (fb_open(w, h) != 0) {
        fprintf(stderr, "fb_open failed\n");
        return 1;
    }
    
    printf("After fb_open:\n");
    printf("GPU available: %d\n", bash_o4_fb_gpu_available());
    printf("GPU active (after open): %d\n", fb_gpu_active());
    printf("GPU reason: %s\n", fb_gpu_reason()[0] ? fb_gpu_reason() : "(none)");
    printf("GPU blocks ready: %d\n", fb_gpu_blocks_ready(w, h));
    printf("GPU tris ready: %d\n", fb_gpu_tris_ready(w, h));
    
    fb_clear(0xFF000000u);
    
    char payload[512];
    sprintf(payload,
        "100000 100000 1000 500 500 1000 "
        "200000 100000 1000 500 500 1000 "
        "150000 200000 1000 500 500 1000 "
        "5000000 100 100 200 200 "
        "255 0 0 -1 0");
    
    printf("\nCalling fb_tris with payload (%zu bytes)...\n", strlen(payload));
    int rc = fb_tris(payload);
    printf("fb_tris returned %d\n", rc);
    
    fb_dump_ppm("test_frame.ppm");
    printf("Frame dumped to test_frame.ppm\n");
    
    fb_gpu_shutdown();
    return 0;
}
