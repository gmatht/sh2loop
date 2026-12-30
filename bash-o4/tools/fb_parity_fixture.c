/* fb_parity_fixture.c — one deterministic scene, FRAMES frames, each dumped.
 *
 *   fb_parity_fixture scene PREFIX
 *       Render the fixed scene at the damage state SH2_FB_DAMAGE names, and
 *       write one PPM per frame: PREFIX-1.ppm … PREFIX-N.ppm. Run it twice —
 *       with SH2_FB_CPU_ONLY=1 and with SH2_FB_GPU=1 — and each pair of files
 *       is a parity comparison of the SAME frame at the SAME damage state.
 *       Frame 1 alone is not evidence: the damage stages (crack mix, CRT,
 *       corrupt noise, flash overlay) are reapplied every frame, and the
 *       device path used to lose one of the inputs after the first frame.
 *       So the scene moves frame to frame (a colour step inside the covered
 *       pixels) and the driver compares frames 1, 2 and a later one. Prints
 *       the paths it took so the driver can tell a real comparison from a
 *       second CPU run:
 *
 *         route=cpu|gpu   gpu_active=0|1  frames=N  reason=<refusal or empty>
 *
 *   fb_parity_fixture precedence-world-last OUT.ppm
 *       The symmetric order: write a frame, THEN submit a world frame. Last
 *       writer owns, so the world must land over the written pixels;
 *       `written_px` is how many written pixels survived (the whole surface
 *       means the world never landed). The later world is a COMPOSITION of
 *       narrow blocks (216 of them, sx=1.0, never wide) tiling the surface,
 *       so the GPU parity gate accepts it and the read-back really lands it;
 *       `readback` is the device's landed-frame delta across the collect, so
 *       an arm where the CPU had to stand in cannot pass as GPU evidence.
 *
 *   fb_parity_fixture precedence OUT.ppm
 *       The frame-write vs pending-world-frame precedence case: submit a
 *       world payload through the same fb_blocks entry a script uses, then
 *       WRITE a frame over the node, then present. Prints
 *
 *         pending=0|1  frame_wins=0|1  stray_px=<n>
 *         resolved=0|1 readback=0|1
 *
 *       The decision is WRITTEN FRAME WINS (fbdev.c `fb_surface_claim`
 *       collects the pending world frame first), so the surface must be the
 *       written frame and no world pixel may survive it. `resolved` is the
 *       step's return (did it have world work to resolve) and `readback`
 *       says the GPU actually landed that frame rather than a CPU replay
 *       standing in for it.
 *
 * Build (no X11 needed; fbwin is dlopen'd):
 *   cc -D_GNU_SOURCE -I ../sh2perl/runtime fb_parity_fixture.c \
 *      ../sh2perl/runtime/fbdev.c ../sh2perl/runtime/fbwin.c \
 *      ../sh2perl/runtime/fb_gpu.c -lm -o /tmp/fb_parity_fixture
 */
#include "fbdev.h"
#include "fb_gpu.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define W 64
#define H 48
#define CRACK_SLOT 9   /* the game's uCrack binding, not a slot this device owns */

/* A textured block plus a crack texture, so the damage stages below have
 * something to mix: on a flat fill every damage stage is invisible and the
 * parity run would prove nothing. The patterns are deliberately
 * asymmetric (a gradient plus one bright texel) so a UV or wrap error
 * moves pixels instead of hiding. */
static void upload_textures(void)
{
    char r[96], g[96], b[96], a[96];
    size_t rn = 0, gn = 0, bn = 0, an = 0;
    int i;
    for (i = 0; i < 16; i++) {
        rn += (size_t)snprintf(r + rn, sizeof r - rn, "%d ", (i * 17) & 0xFF);
        gn += (size_t)snprintf(g + gn, sizeof g - gn, "%d ", (i * 5 + 40) & 0xFF);
        bn += (size_t)snprintf(b + bn, sizeof b - bn, "%d ", (i == 5 ? 255 : (i * 31) & 0xFF));
        an += (size_t)snprintf(a + an, sizeof a - an, "%d ", (i * 13 + 60) & 0xFF);
    }
    fb_texture(0, r, g, b, 16, 4, 0);
    fb_texture(CRACK_SLOT, r, g, a, 16, 4, 1);
}

/* Frames rendered per run. The driver compares 1, 2 and 4, so the run
 * has to reach the last of them. */
#define PARITY_FRAMES 4

/* The scene: two blocks at a fixed camera, one of them damaged (slot 9 +
 * repair level 40, so the crack mix is part of the frame).
 *
 * NO WIDE (floor/ceiling) PLANE HERE, and that is deliberate: the wide-xz
 * branch is the one place where the GPU and CPU frames measurably disagree
 * today (a 20-unit plane at a grazing angle, max_abs ~200). A parity fixture
 * that started from a known divergence could not tell a damage regression
 * from it, so this scene is the part the two paths agree on EXACTLY (0
 * differing pixels) and a mismatch here means the state under test broke
 * something. The wide rule itself is pinned by the C boundary test
 * (fb_wide_box, fbdev-test.c) and tools/fb_wide_pin.sh. */
/* The payload of frame N. The blocks, the camera and both damage levels
 * (9 and 40) are the same in every frame — the damage state is the thing
 * under test, so it must not change under the comparison. What changes is
 * the second block's red: a step inside its covered pixels, so frame N is a
 * different picture from frame N-1 (a later frame that silently re-compared
 * a stale surface would look like a pass) while the coverage, and with it
 * every edge and fill decision, stays identical to the frame whose parity is
 * already proven. Moving the cube would change coverage too, and an edge
 * pixel is a different question from a damage stage. */
static void scene_payload_at(int frame, char *buf, size_t cap)
{
    double r = 0.90 - 0.05 * (double)(frame - 1);
    snprintf(buf, cap,
             "0 1 6 1 1 1 0.80 0.70 0.50 0 9\n"
             "1 1 5 0.8 0.8 0.8 %.2f 0.20 0.20 0 40\n", r);
}

static int run_scene(const char *prefix)
{
    int gpu, f;
    char path[1024], payload[256];
    fb_open(W, H);
    upload_textures();
    fb_set_camera(0.0, 1.6, 2.0, 180.0, 0.0);
    fb_frag_view(W, H);
    fb_frag_flags(0, 0);          /* SH2_FB_DAMAGE decides the rest */
    for (f = 1; f <= PARITY_FRAMES; f++) {
        /* ONE CLEAR PER FRAME, the way a program frames its world. It is not
         * cosmetic: the clear is what resets the CPU rasterizer's depth
         * buffer (fb_clear), so without it frame 2 draws into frame 1's
         * depths, every cube loses the depth test and the frame is a copy of
         * the previous one — the first version of this loop did exactly
         * that and compared four identical pictures. It is also the call
         * whose clear is DEFERRED on the device path, so a frame that lands
         * has to retire it; four frames exercise that.
         */
        fb_clear_black();
        scene_payload_at(f, payload, sizeof payload);
        /* fb_world, not fb_blocks: it is the same contract at RUNTIME — one
         * payload, one submit, the GPU when SH2_FB_GPU=1 and the CPU
         * otherwise (fbdev.h). fb_blocks is the CPU rasterizer's own entry,
         * and the GPU's compare mode calls it to build its reference frame
         * (hence the replay guard), so using it here would prove the CPU
         * path against itself. fb_present is the frame boundary: it collects
         * a pending world frame, so the dump below is a presented surface and
         * not a half-drawn one. */
        fb_world(payload);
        /* The overlay after the world LANDS and before the present — the
         * game's own order (fb_world_collect, then the HUD, then
         * fb_present). It is also what makes frame N a different picture
         * from frame N-1 without touching the world's coverage: the block
         * colour cannot do that, because the crack mix saturates at these
         * damage levels and covers the tint (measured: four identical
         * frames with a stepping tint). A bar whose width follows the frame
         * number changes pixels in both arms and in every damage state, so
         * a stale surface compared with itself cannot pass as frame 2. */
        fb_world_collect();
        fb_span(H - 3, 2, 4 * f, 0xF0, 0x30, 0x30);
        fb_present();
        snprintf(path, sizeof path, "%s-%d.ppm", prefix, f);
        if (fb_dump_ppm(path) != 0) {
            fprintf(stderr, "fb_parity_fixture: cannot write %s\n", path);
            return 2;
        }
    }
    gpu = fb_gpu_active();
    printf("route=%s gpu_active=%d frames=%d reason=%s\n",
           gpu ? "gpu" : "cpu", gpu, PARITY_FRAMES, fb_gpu_reason());
    return 0;
}

/* A frame of ONE colour, in the node's write layout (B,G,R,X per pixel). */
static char *solid_frame(unsigned char b, unsigned char g, unsigned char r)
{
    size_t n = (size_t)W * (size_t)H * 4u, i;
    char *buf = (char *)malloc(n + 1);
    if (!buf) return NULL;
    for (i = 0; i < n; i += 4) {
        buf[i] = (char)b; buf[i + 1] = (char)g; buf[i + 2] = (char)r; buf[i + 3] = (char)0xFF;
    }
    buf[n] = 0;   /* fb_frame takes a NUL-terminated byte string */
    return buf;
}

/* 12x18 narrow blocks, one unit apart, at z=6: every sx is 1.0 world unit
 * (< FB_WIDE_X), and together they cover the whole 64x48 surface at the
 * precedence camera. Colour 0.8/0.7/0.5 is not the written frame's colour,
 * so a surviving written pixel is unambiguous. */
static void build_narrow_cover(char *buf, size_t cap)
{
    int k, i;
    size_t n = 0;
    for (k = 0; k < 18; k++) {
        double y = 1.6 + ((double)k - 8.5);
        for (i = 0; i < 12; i++) {
            double x = (double)i - 5.5;
            int w = snprintf(buf + n, cap - n,
                             "%.1f %.1f 6 1 1 0.5 0.80 0.70 0.50 0 0\n",
                             x, y);
            if (w <= 0 || (size_t)w >= cap - n) return;  /* keep it NUL-terminated */
            n += (size_t)w;
        }
    }
}

static int run_precedence(const char *out)
{
    /* The frame is a colour the scene does not contain at all, so a
     * surviving world pixel is unambiguous rather than "close". */
    const unsigned char FB_ = 0x11, FG = 0xEE, FR = 0x33;
    char payload[256];
    char *frame = solid_frame(FB_, FG, FR);
    const uint32_t want = 0xFF000000u | ((uint32_t)FR << 16) | ((uint32_t)FG << 8) | FB_;
    int pending, x, y, stray = 0;
    const uint32_t *surf;

    if (!frame) return 2;
    fb_open(W, H);
    fb_clear(0xFF000000u);
    upload_textures();
    fb_set_camera(0.0, 1.6, 2.0, 180.0, 0.0);
    /* The world path needs the fragment stage set up exactly as a program
     * does (run_scene does); without it `fb_world` records nothing, and a
     * precedence arm whose world never drew would pass vacuously. */
    fb_frag_view(W, H);
    fb_frag_flags(0, 0);
    scene_payload_at(1, payload, sizeof payload);
    fb_world(payload);                 /* the world channel (GPU when asked) */
    pending = fb_gpu_frame_pending();
    fb_frame(frame);                   /* the written channel, right after */
    fb_present();
    free(frame);

    surf = fb_surface(&x, &y);
    if (!surf) { fprintf(stderr, "fb_parity_fixture: no surface\n"); return 2; }
    for (x = 0; x < W * H; x++) {
        if (surf[x] != want) stray++;
    }
    printf("pending=%d frame_wins=%d stray_px=%d resolved=%d readback=%d"
           " gpu_active=%d reason=%s\n",
           pending, stray == 0, stray, fb_surface_claim_resolved(),
           fb_surface_claim_readback(), fb_gpu_active(), fb_gpu_reason());
    if (fb_dump_ppm(out) != 0) return 2;
    return stray == 0 ? 0 : 1;
}

/* The symmetric order: the frame is written FIRST, then a world frame is
 * submitted. The same rule applies from the other side — whoever wrote last
 * owns the surface — so the world must land OVER the written frame; one
 * surviving written pixel would mean the surface was stamped in the wrong
 * order. The world payload is a single full-surface block so "landed" is
 * exact on both routes: the CPU rasterizer replaces what it covers, and the
 * GPU read-back replaces every pixel, so the required count is 0 either
 * way. */
static int run_precedence_world_last(const char *out)
{
    const unsigned char FB_ = 0x11, FG = 0xEE, FR = 0x33;
    char payload[16384];   /* 216 narrow records fit with room to spare */
    char *frame = solid_frame(FB_, FG, FR);
    const uint32_t want = 0xFF000000u | ((uint32_t)FR << 16) | ((uint32_t)FG << 8) | FB_;
    int pending, gpu, x, y, survive = 0, landed0, readback;
    const uint32_t *surf;

    if (!frame) return 2;
    fb_open(W, H);
    fb_clear(0xFF000000u);
    upload_textures();
    fb_set_camera(0.0, 1.6, 2.0, 180.0, 0.0);
    fb_frag_view(W, H);
    fb_frag_flags(0, 0);
    fb_frame(frame);                   /* the written channel first (presents) */
    free(frame);
    /* A FULL-COVERAGE COMPOSITION OF NARROW BLOCKS, not one wide plane.
     * The surface is 64x48; at this camera a 1x1 unit block at z=6 covers
     * 6x3 px, so a 12x18 grid one unit apart covers every pixel with
     * overlap. Every block's sx is 1.0 (< FB_WIDE_X=1.1), which matters:
     * a WIDE box takes the world-xz tiling path, and that is the one shape
     * the GPU fragment stage and the CPU painter do not agree on — the
     * parity gate then keeps the CPU frame, so a wide arm would "pass"
     * while proving only the CPU fallback. With this composition the gate
     * agrees exactly (0 px, max_abs=0) and the read-back lands the frame,
     * which the `readback` delta below asserts. */
    build_narrow_cover(payload, sizeof payload);
    fb_world(payload);                 /* the newer statement, submitted after */
    gpu = fb_gpu_active();
    pending = fb_gpu_frame_pending();
    landed0 = fb_gpu_landed_frames();  /* frames the device has landed so far */
    fb_world_collect();                /* the same boundary a program uses */
    readback = fb_gpu_landed_frames() > landed0;
    surf = fb_surface(&x, &y);
    if (!surf) { fprintf(stderr, "fb_parity_fixture: no surface\n"); return 2; }
    for (x = 0; x < W * H; x++) {
        if (surf[x] == want) survive++;
    }
    printf("order=world-last pending=%d world_wins=%d written_px=%d readback=%d"
           " gpu_active=%d reason=%s\n",
           pending, survive == 0, survive, readback, gpu, fb_gpu_reason());
    if (fb_dump_ppm(out) != 0) return 2;
    return survive == 0 ? 0 : 1;
}

int main(int argc, char **argv)
{
    const char *mode = argc > 1 ? argv[1] : "scene";
    const char *out = argc > 2 ? argv[2] : "/tmp/fb_parity";
    if (!strcmp(mode, "scene")) return run_scene(out);
    if (!strcmp(mode, "precedence")) return run_precedence(out);
    if (!strcmp(mode, "precedence-world-last")) return run_precedence_world_last(out);
    fprintf(stderr, "usage: %s scene PREFIX | precedence OUT.ppm | precedence-world-last OUT.ppm\n", argv[0]);
    return 2;
}
