Fixed-scene fixtures for check_js_gpu_parity.sh (in-repo, repeatable).
- tris-1280x720.bin, tris-320x240.bin: builder tris dumps (300 tris x 224 bytes)
  of the --first-frame scene at each size. Regenerate only with a temporary
  SH2_DUMP_TRIS hook in fb_draw.rs (removed in the shipped tree); do not leave
  the hook in place.
- oracle-1280x720.ppm, oracle-320x240.ppm: saved JS oracle frames (reference).
- mask-WxH.ppm: HUD/gun overlay mask (nonzero = exclude). Built as pixels where
  GPU == oracle but tris-only JS render differs (overlay wins).
- tex/: 32px texture caches used by the JS reference (seed 20240812).
GPU renders are not stored here; pass GPU=/path/to/frame.ppm (default /tmp/gpu-WxH.ppm).
