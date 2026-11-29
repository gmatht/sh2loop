/* fb_gpu_refuse_baseline.c -- pinned parity-gate refusal baseline witness.
 *
 * PURPOSE
 *   Pin the EXISTING refusal/parity-plus-restore behavior as a stable,
 *   runnable regression baseline for the fill-rule divergence class.
 *
 * WHAT IT EXERCISES (real contract nodes, same as the emitted C):
 *   - fb_open / fb_clear  (device surface)
 *   - one batched fb_blocks payload record
 *   - the emitted host-split guard:
 *         if (!_sh_gpu_blocks(payload)) { fb_blocks(payload); }
 *   - _sh_gpu_flush() before fb_present()
 *   - fb_present()  (CPU frame is presented when GPU declines)
 *
 * BUILD NOTE
 *   This is a HEADLESS witness: it links fbdev.c alone and does NOT require
 *   X11 or a window. fbwin is dlopened at runtime by fbdev for the display
 *   path; here we exercise the device surface + CPU fallback path, which is
 *   exactly the headless case the refusal baseline must cover.
 *
 * EXPECTED BEHAVIOR HERE
 *   This box has no Vulkan dispatch that satisfies the emitted
 *   libbash_o4.so contract (the built libbash_o4.so is a compute/
 *   Rust FFI cdylib without the bash_o4_fb_gpu_* graphics symbols the
 *   C backend dlopen's). So _sh_gpu_blocks refuses with the documented
 *   reason, the CPU fb_blocks runs, and the frame is CPU-owned.
 *   That is the BASELINE we pin: refuse -> CPU frame kept, with a reason.
 *
 * WHAT THIS DOES NOT DO
 *   - It does NOT claim a byte-identical GPU frame.
 *   - It does NOT fabricate an oracle frame.
 *   - It does NOT close the 8-px row-27 fill-rule divergence.
 *     The divergence is documented as an OPEN refusal baseline here
 *     (see bash-o4/docs/PRECONDITIONS.md).
 *
 * OUTPUT
 *   Writes a PPM of the presented frame to the path given as argv[1]
 *   (or skips dump if argv[1] is "-" / empty). Prints a one-line verdict
 *   JSON-ish status to stdout so the harness can assert against it.
 */

#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>

#include <fbdev.h>
#include <fb_gpu.h>

static void write_ppm(const char *path, int w, int h)
{
    const uint32_t *surf;
    int sw, sh;
    FILE *f;
    size_t i, n;

    if (!path || !*path || strcmp(path, "-") == 0)
        return;

    surf = fb_surface(&sw, &sh);
    if (!surf || sw != w || sh != h) {
        fprintf(stderr, "baseline: cannot read surface for dump (w=%d h=%d surf_w=%d surf_h=%d)\n",
                w, h, sw, sh);
        return;
    }

    f = fopen(path, "wb");
    if (!f) {
        fprintf(stderr, "baseline: cannot open ppm path %s\n", path);
        return;
    }
    fprintf(f, "P6\n%d %d\n255\n", w, h);
    n = (size_t)w * (size_t)h;
    for (i = 0; i < n; i++) {
        uint32_t p = surf[i];
        uint8_t r = (uint8_t)((p >> 16) & 0xFF);
        uint8_t g = (uint8_t)((p >> 8) & 0xFF);
        uint8_t b = (uint8_t)(p & 0xFF);
        uint8_t tx[3] = { r, g, b };
        if (fwrite(tx, 1, 3, f) != 3) {
            fprintf(stderr, "baseline: ppm write error\n");
            break;
        }
    }
    fclose(f);
}

int main(int argc, char **argv)
{
    const char *ppm_path = (argc > 1) ? argv[1] : NULL;
    int w = 64, h = 48;
    int ok;
    const char *reason;
    int gpu_active;
    char verdict[1024];

    /* Initialize device surface (fbdev RAM path here; no /dev/fb0 mmap). */
    if (fb_open(w, h) != 0) {
        fprintf(stderr, "baseline: fb_open failed\n");
        return 2;
    }
    fb_clear(0);

    /*
     * A minimal single-record batched payload. This is the same contract
     * shape the gallery hex witness reaches for the device write
     * (fb_blocks(payload)). It is NOT an attempt to reproduce the full
     * game frame or the 8-px divergence by itself; it exercises the
     * refusal/restore path on a tiny deterministic payload.
     *
     * Canonical cpu oracle for this one-record scene (fbdev "x y z sx sy
     * sz r g b tx dam" with tx=0, dam=0): a flat-colored cube drawn via
     * the device rasterizer. We do NOT assert a GPU value for it here.
     */
    {
        const char *payload =
            "0 0 2 1 1 1 0.2 0.6 0.9 0 0\n"; /* one record, near the origin */
        /*
         * Emit the EXACT host-split shape the C backend uses for an
         * accepted draw site. When the GPU path declines (host missing/
         * no device/unsupported), the CPU call runs. When it accepted, it
         * returns 1 and the CPU call is skipped; the payload is queued so
         * the flush can reconstruct the CPU frame if the readback later
         * fails.
         */
        if (!_sh_gpu_blocks(payload)) {
            fb_blocks(payload);
        }
    }

    /*
     * Present-point reconciliation, exactly as emitted before
     * fb_present(). On the parity-gate default this is where a GPU frame
     * would be compared and the CPU frame kept on a mismatch; here the
     * GPU path has declined, so this returns 0 and the CPU frame remains.
     */
    ok = _sh_gpu_flush();

    /* Present the frame (CPU-owned here). */
    fb_present();

    /* Report status for the harness to assert against. */
    gpu_active = fb_gpu_active();
    reason = fb_gpu_reason();

    snprintf(verdict, sizeof verdict,
             "status=refused_expected "
             "gpu_active=%d "
             "flushed=%d "
             "reason=%s",
             gpu_active, ok, reason ? reason : "(none)");

    /* Log the baseline verdict to the gpu log path too, for inspection. */
    FILE *logf = fopen("/tmp/sh2-fb-gpu-baseline.log", "a");
    if (logf) {
        fprintf(logf, "[baseline pid=%ld] %s\n", (long)getpid(), verdict);
        fclose(logf);
    }

    fprintf(stdout, "%s\n", verdict);

    /* Dump the CPU-presented frame for the harness to keep as the pinned
     * baseline artifact. */
    write_ppm(ppm_path, w, h);

    fb_gpu_shutdown();
    return 0;
}
