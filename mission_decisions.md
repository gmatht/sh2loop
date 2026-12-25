# Mission: transple backends into js — first target decision

Date: 2026-12-18

## What this turn decided

Concrete first backend file path to translate:
- `/home/john/src/sh2loop/sh2perl/js-backends/_test_program_from_jsrunner.mjs`

Target JS output shape:
- One runnable `.mjs` artifact that imports the JS backend namespace the
  emitter generates, exercises one `sh2.*` call site end to end, and exposes
  a known stderr / marker behavior so the artifact can be verified against
  the runtime mirror.
- Specific call site for the first artifact:
  - `sh2.param("slice", "!ref", "0", "2")`
- Expected output shape:
  - stdout: one line with a marker produced through a safe `toString()` path,
    because the bad-slice refusal wrapper's `.join()` exits 1.
  - stderr: the refusal message the runtime mirror emits for that shape.

Why this first file:
- It is the smallest file that exercises a real emitter-shaped import and one
  `sh2.*` surface item, with a behavior we already have a wording for.
- It is scoped to the slice/`!` refusal, which is already attached to this
  task and already has a runtime mirror (`sh2perl/harness/sh2-namespace.mjs`)
  and a JS backend mirror (`sh2perl/js-backends/sh2-namespace.mjs` +
  `sh2-js-backends-slice.mjs`).
- It gives a concrete artifact shape to translate toward before widening to
  more call sites or more shapes.

What has not started yet:
- No translation code has been written.
- No emitter/renderer work has started.
- The artifact above is the probe/anchor for the next pass, not a generated
  output of the final emitter.

Reference harness used to understand the wiring:
- `sh2perl/harness/js-runner.mjs`
- `sh2perl/js-backends/harness-js-runner-wire.mjs`
- `sh2perl/js-backends/harness-js-runner-smoke.mjs`
- `sh2perl/js-backends/_test_program.mjs`

Open questions for the next pass:
- Confirm whether the first translated artifact should be one `.mjs` file that
  runs directly under node, or one generated program that runs under
  `js-runner.mjs` with `--ns` pointing at the JS backend namespace.
- Confirm the exact first surface item if this probe is too narrow or the wrong
  one.
- Decide whether the mission target is the existing JS backend namespace module
  or an emitter-generated replacement for it.

## 2026-12-21: proofs slice blocked on VERUS_BIN

The Verus proofs/manifest slice is PARKED: no Verus binary exists on this box
(`/opt/verus-0.2026.10.18.7d82994/verus` is absent, and a search of /opt,
/usr/local and the cargo/cache dirs found no other install), so
`harness/verus-gate.sh` exits 2 with "nothing verified". Resume when
`VERUS_BIN` points at a Verus install: run the gate, then land the regenerated
proofs with their source slices.

Other pile dispositions: the locale-sort experiment is parked on branch
`wip/locale-sort-2026-12-21` (unverified); the JS cleanup, the shIR source
slice and the rust scaffold slice are landed on `m6-seams`.
