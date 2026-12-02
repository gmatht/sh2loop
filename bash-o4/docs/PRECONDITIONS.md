# Preconditions — GPU lift / parity → oracle → render+readback → perf

## Scope of this document

This documents the **preconditions** for the full performance/acceptance pipeline,
stated in the plan's own terms, for this workspace snapshot
(`/home/john/src/sh2loop-backends-sh-fb0`, 2026-11-24).

The pipeline is gated and ordered:

1. **P1 correctness/parity gate** — fill-rule divergence handled so the second
   witness is not silently accepted as GPU-authoritative.
2. **P2 oracle acceptance** — j.cmd/JS/bash (Phase 0) matrix + deterministic state
   hooks recaptured.
3. **P3 GPU render+read-back path** — offscreen draw with the read-back landing in the device surface (there is no swapchain or WSI) proven and exercised on a real target.
4. **P4 perf** — measured on the real target, gated on P1–P3.

This snapshot implements **P1 here (pinned refusal/restore baseline)**, and states
**P2, P3 blocked**, and **P4 gated**. It does **not** fabricate an oracle matrix, and
does **not** fake a GPU-path validation.

---

## P1 — Correctness/parity (closed here in the pinned sense)

**Status: pinned refusal/restore baseline here; divergence itself remains an OPEN
refusal baseline.**

What "closed here" means in this snapshot is deliberately narrow and honest: the
runtime's **existing** parity-gate + refuse>guess contract is pinned and asserted as a
stable baseline, not quietly changed and not falsely claimed to be a match.

### What is pinned/asserted here

- **Parity-gate default contract is explicit and exercised.**
  The default is **compare-on-readback with CPU restore on mismatch**, and
  **GPU-authoritative frame is NOT the default**. The GPU-authoritative escape is
  opt-in only: `SH2_FB_GPU_PROVE=raw` (or `SH2_FB_GPU_RAW=1`). This is the
  load-bearing policy stated in `sh2perl/runtime/fb_gpu.c` (`read_env_mode`) and
  `sh2perl/runtime/fb_gpu.h`. This snapshot asserts that contract surface with a
  runnable check (`tools/fb_gpu_parity_contract_check.sh`).

- **Refusal is not silent.**
  A GPU-enabled run that falls back prints the stable refusal reason to the log and
  (for an explicitly GPU-enabled run) to stderr+stdout, and the reason is queryable
  via `fb_gpu_reason()`. This snapshot asserts the logging contract
  (`SH2_FB_GPU_LOG`) with a runnable check.

- **CPU fallback is the authoritative frame when the GPU path declines.**
  The emitted host-split shape is
  `if (!_sh_gpu_blocks(payload)) { fb_blocks(payload); }` with `_sh_gpu_flush()` before
  `fb_present()`. When the GPU path declines (no host, no device, refused draw, or a
  frame already marked CPU), the CPU `fb_blocks` runs and the CPU frame is presented.
  This snapshot pins that path with a runnable refusal baseline witness
  (`tools/fb_gpu_refuse_baseline.c` + `tools/fb_gpu_refuse_baseline.sh`) and keeps a
  stable baseline artifact under `oracles/witness/`.

- **Already-fixed correctness bugs stay fixed.**
  The milli-scaling fix and the handedness/y-orientation + readback un-mirror fix
  remain fixed (per `BUGS_FOUND.md`). This snapshot does **not** re-open them.

### What is NOT closed here

- **The 8-px row-27 fill-rule divergence on the second witness is documented as an
  OPEN refusal baseline, not closed.**
  Per `GENERAL-GPU-LIFT.md` §6.5, the divergence is caused by fbdev's `>= 0`
  half-plane coverage rule vs Vulkan's top-left rule, localized to row 27, and cannot
  be closed by tolerance. The plan names the only two closure options:

  1. a software rasterizer that reimplements fbdev's fill rule, or
  2. a fbdev fill-rule change that alters the CPU device's own pixels and its byte
     parity with bash.

  This snapshot does **not** implement either. It treats the divergence as a named,
  assertable **refusal baseline**: the system refuses the GPU-authoritative frame for
  the divergence class and keeps the CPU frame, with a reason. That is a real,
  stable precondition for the parity gate; it is not a claim that parity is achieved.

- **No byte-identical GPU frame is claimed for the divergence.**
  `tools/fb_gpu_refuse_baseline.sh` explicitly asserts it does **not** claim a
  byte-identical GPU frame.

---

## P2 — Oracle acceptance (BLOCKED)

**Status: BLOCKED — missing in this snapshot.**

Per `bash-o4/docs/PHASE2_GPU.md`, the acceptance gate is **j.cmd/JS/bash (Phase 0)**,
and this snapshot lacks the recaptured oracle matrix and deterministic state hooks.

### Required matrix (from the plan/PHASE2_GPU.md)

- Oracle = **j.cmd/JS/bash (Phase 0)**, not CPU `rb_*` captures and not legacy
  `fb0-cpu` captures (those are labeled legacy-compat only).
- Required cases: **base + CRT + CORRUPT + flash + crack/damage (slot 9 /
  `rbp_fdam`) + HUD/overlay**, at **320×240 and 800×600**, with deterministic keys /
  canonical state, measured `maxd/badpx` per case, all within the explicit Phase-0
  tolerance.
- Acceptance = **oracle-equivalent**, never "byte-identical to buggy CPU/legacy
  captures".

### What is absent here

- **`bash-o4/oracles/phase0` is absent.**
- **`jcmd-ref` is absent.**
- The deterministic-state hooks for the full mode set (CRT/CORRUPT/flash/crack/HUD/
  geometry) are **absent**.

### Consequence

No acceptance claim is valid in this snapshot. This session will **not fabricate**
oracle artifacts. If the oracle matrix and state hooks exist elsewhere (another checkout,
artifact, or machine), the precondition work is to bring the relevant reference set into
scope and align it to this snapshot's surface/mode contract. If they do not exist at all,
the precondition work starts with recapturing them from the j.cmd/JS/bash reference path —
a measurement/recapture effort, not a small code edit.

Note: `bash-o4/oracles/fb0-cpu/` **does exist here** and is used as the documented
base-CPU-phase-0 reference (frame-1 PPMs + audit/plan). That is the honest anchor for
"the CPU path is the semantic reference for the base scene," not the full acceptance
matrix.

---

## P3 — GPU render+read-back path (no swapchain; BLOCKED here)

**Status: BLOCKED — this environment does not validate the GPU path on Nvidia or
Lavapipe; CPU fallback remains authoritative.**

**What this is now:** the host renders offscreen and the frame is read back into
the device surface (`bash_o4_fb_gpu_readback_bgrx`); presenting is `fb_present`
on the CPU/window side. There is no swapchain, no WSI and no present call inside
the runtime — the `fb_gpu` present-frame/readback stubs that promised one were
deleted 2026-12-02 (see `CHANGELOG.md`).

### What exists

- **Scaffold/wiring exists**, per `sh2perl/runtime/fb_gpu.c/.h` and
  `bash-o4/src/fb_gpu_ffi.rs`:
  mode/env handling, fallback reasons, logging to `SH2_FB_GPU_LOG`, counters via
  `fb_gpu_log_counters()`, the verify-against-the-CPU-firewall path
  (`SH2_FB_GPU_PROVE=compare`) + restore-CPU on mismatch, and the emitted
  host-split draw site + flush.

### What does not

- The **offscreen render + read-back `rb_frag`-parity pipeline is not proven here.**
- **The GPU path is not runnable/validated on Nvidia or Lavapipe in this environment.**
- Concretely, the built `libbash_o4.so` in this snapshot exists as a file but is a
  compute/Rust-FFI cdylib that does **not** export the `bash_o4_fb_gpu_*` graphics
  symbols (`available`/`open`/`draw_blocks_text`/`readback_bgrx` and the batch symbols)
  the emitted C dlopen's from it, so the emitted `_sh_gpu_blocks` path refuses with a
  host-symbol reason on this box. That is the honest, observable reason the GPU path
  is blocked here, and it is what the refusal baseline witnesses (refusal reason:
  "GPU not enabled ..." under the default gate here).

### Consequence

CPU fallback remains the authoritative path until a proven pipeline passes oracle gating
**on a host that exports the graphics symbols**. This snapshot does not assert the GPU
path works; it asserts the refusal/restore contract when it does not.

---

## P4 — Perf (gated on P1–P3)

**Status: gated — not run, no perf numbers reported.**

Per `bash-o4/docs/PHASE2_GPU.md` Phase 5, perf applies **only after oracle
parity/acceptance** on a proven, oracle-equivalent GPU pipeline.

- Profiling hook (`SH2_FB_GPU_PROFILE=1`) and counters exist and are usable when the
  GPU path is active.
- This snapshot does **not** report perf numbers.
- When P1–P3 are met, perf is measured on the real target and reported **Nvidia vs
  Lavapipe separately** (Lavapipe correctness-only), with the stated target: collapse
  ~1.07 s render (~815k `rb_frag`) into GPU frame time with **one submit + one
  read-back per frame** (the read-back is the delivery, not a probe).

---

## Precondition checklist (this snapshot)

- [x] **P1 refusal/restore contract explicit and asserted** — `fb_gpu_parity_contract_check.sh`
      passes; refusal is not silent; CPU fallback is authoritative when the GPU declines.
- [x] **P1 pinned refusal baseline witness runs and reproduces** — `fb_gpu_refuse_baseline.sh`
      passes; stable baseline artifact under `oracles/witness/`.
- [ ] **P1 fill-rule divergence closed** — NOT done; documented as OPEN refusal baseline
      (8 px, row 27; fbdev `>= 0` vs Vulkan top-left; closure requires a fill-rule
      rasterizer or a fbdev fill-rule change, both out of scope here).
- [ ] **P2 oracle matrix present** — blocked; `bash-o4/oracles/phase0` and `jcmd-ref`
      absent; not fabricated here.
- [ ] **P2 deterministic state hooks present** — blocked; full mode set (CRT/CORRUPT/
      flash/crack/HUD) not recaptured here.
- [ ] **P3 GPU render+read-back path proven** — blocked; no validated GPU host here;
      the built `libbash_o4.so` exists but does not export the `bash_o4_fb_gpu_*`
      graphics dispatch symbols the emitted C dlopen's, so the GPU path refuses here;
      CPU fallback remains authoritative.
- [ ] **P4 perf measured on real target** — gated on P1–P3; not run; no perf numbers
      reported.

---

## Terminology (mirrored from the plan)

- **Parity gate** — the default compare-on-readback + CPU-restore-on-mismatch policy.
- **GPU-authoritative frame** — the `SH2_FB_GPU_PROVE=raw` escape, not the default.
- **Oracle** — j.cmd/JS/bash (Phase 0); CPU `rb_*`/legacy `fb0-cpu` are not acceptance
  references.
- **Refuse > guess** — never render an unproven/mismatched frame on GPU.
- **CPU fallback remains authoritative** — until a proven pipeline passes oracle gating.
- **Lavapipe** — correctness-only here, not a perf target.
