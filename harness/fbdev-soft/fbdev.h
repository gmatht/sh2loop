/* fbdev.h — harness software device for the fbdev-gpu-* byte anchors.
 *
 * The real device (`sh2perl/runtime/fbdev.c`) rasterizes a payload into a
 * pixel buffer and needs a framebuffer, an X11 display or a PPM dump to be
 * observed; on a headless box with no writable /dev/fb0 it cannot be run
 * against a shell script at all. This header is the same device protocol at
 * the byte level: every dispatch hands its payload to the device, and the
 * device records it as one payload terminated by its line separator. That is
 * precisely the byte stream a shell's `echo PAYLOAD > /dev/fb0/VERB` puts on
 * the real device, so a program's dispatch stream can be compared between
 * bash and generated C.
 *
 * Payloads are verbatim plus one '\n' terminator; the sink is the file named
 * by $FB_SOFT_SINK, or stdout. No X, no root, no framebuffer.
 */
#ifndef SH2_FBDEV_SOFT_H
#define SH2_FBDEV_SOFT_H

#include <stdint.h>

void fb_blocks(const char *payload);
void fb_overlay(const char *payload);
void fb_overlay_flash(const char *payload);

/* The PRESENT primitive — what `echo swap > /dev/fb0/call` names. It takes
 * no argument (a payload the call cannot carry is refused by the transform),
 * so the device's present command line is the fixed text "swap"; the sink
 * records it as one line, which is the byte stream the shell's write puts on
 * the device. Returns 0, matching runtime/fbdev.c's actual return (the
 * device carries no failure signal). */
int fb_present(void);

#endif
