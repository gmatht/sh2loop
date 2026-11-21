/* fbdev_soft.c — the harness software device (see fbdev.h). */
#include "fbdev.h"

#include <stdio.h>
#include <stdlib.h>

static FILE *sink(void) {
    static FILE *f;
    static int tried;
    if (!tried) {
        const char *p = getenv("FB_SOFT_SINK");
        tried = 1;
        f = (p && *p) ? fopen(p, "w") : stdout;
        if (!f) {
            perror("fb_soft: FB_SOFT_SINK");
            exit(2);
        }
    }
    return f;
}

/* One dispatch: the payload verbatim, then the device's line separator.
 * Sequential dispatches therefore produce exactly the byte stream one
 * write per dispatch produces, and a batched dispatch (payload lines joined
 * by '\n') produces the same bytes. */
static void dispatch(const char *payload) {
    FILE *f = sink();
    fputs(payload, f);
    fputc('\n', f);
}

/* The present command: the shell spelling is `echo swap > …/call`, and a
 * present carries no payload of its own. runtime/fbdev.c returns 0. */
int fb_present(void) { dispatch("swap"); return 0; }

void fb_blocks(const char *payload) { dispatch(payload); }
void fb_overlay(const char *payload) { dispatch(payload); }
void fb_overlay_flash(const char *payload) { dispatch(payload); }
