# KWINBUG — external monitor left disabled by the NVIDIA suspend hook

External display (HDMI-A-4) goes blank after suspend and **stays** blank until
the DRM device is re-registered — i.e. until a reboot. KWin reports the output
as enabled the whole time.

- **Status:** root cause identified with evidence; driver-level fix applied;
  **not yet verified across a real suspend/resume cycle** (see
  [What is NOT proven](#what-is-not-proven)).
- **Machine:** Ubuntu 26.04.1 LTS, kernel `7.0.0-44-generic`,
  NVIDIA open module `595.112.07`, KWin/Plasma `6.6.7`.
- **Hardware:** Aero 17 XB — Intel CometLake-H GT2 (iGPU, `card1`,
  `0000:00:02.0`) + NVIDIA RTX 2070 SUPER Max-Q (dGPU, `card2`,
  `0000:01:00.0`), discrete, **no display mux**.
- **Monitor:** Dell AW3225QF on `HDMI-A-4`, which is wired to the **dGPU**.

---

## Symptom

After resume the external screen is blank. Everything at the compositor level
claims it is fine:

| Source | Reports |
|---|---|
| `kscreen-doctor -o` / `kscreen-console` | `enabled`, mode `3840x2160@60`, position set |
| `wl_output` (clients) | `HDMI-A-4` current mode `3840x2160@60` |
| `compositingType` | `gl2`, `openGLIsBroken: false` |

The kernel and GPU disagree:

| Source | Reports |
|---|---|
| `/sys/class/drm/card2-HDMI-A-4/dpms` | **`Off`** |
| `/sys/class/drm/card2-HDMI-A-4/enabled` | **`disabled`** |
| `/sys/class/drm/card2-HDMI-A-4/status` | `connected` (monitor is present) |
| `nvidia-smi --query-gpu=display_active` | **`Disabled`**, `P8`, ~9.7 W, 300 MHz, 0 % util |

`/dev/fb1` = `nvidia-drmdrmfb` @ `3840x2160` exists, so `nvidia_drm.modeset=1`
took effect and the framebuffer path is bound. It is the **CRTC attach** that
never happens.

Re-running `kscreen-doctor output.HDMI-A-4.enable` "succeeds" and changes
nothing in the kernel — it rewrites KWin's config, not the hardware.

---

## Root cause

**The output is disabled on *suspend*, not on resume.** The first read of the
log suggests otherwise, because the loud errors appear at the resume boundary;
they are a separate, later symptom.

`nvidia-suspend.service` declares `Before=systemd-suspend.service` and runs
`/usr/bin/nvidia-sleep.sh suspend`. That script performs an X11-era `chvt 63`
and then writes `suspend` to `/proc/driver/nvidia/suspend`, which makes
`nvidia_drm` **unregister `card2`/`renderD128`/`renderD129`**. This happens
**before the machine sleeps**, while KWin is still running and holding the
device. KWin fails its atomic modeset test, disables the output as its
fallback, and never re-probes after resume.

Proof from the systemd transaction log — the teardown completes before sleep
even starts:

```
13:56:27  nvidia-suspend.service: Starting
13:56:28  kwin: Failed to open /dev/dri/renderD128 device (No such device)
13:56:28  kwin: drmModeListLessees() failed: Permission denied
13:56:28  kwin: Atomic modeset test failed! Permission denied
13:56:28  kwin: Applying output configuration failed!          <-- output off, permanent
13:56:28  nvidia-suspend.service: Finished
13:56:28  systemd-suspend.service: Starting                    <-- machine sleeps only now
13:56:28  kernel: PM: suspend entry (deep)
13:58:14  kernel: PM: suspend exit
13:58:15  nvidia-resume.service: Starting
```

Failure counts per boot:

| Boot | `Applying output configuration failed!` |
|---|---|
| `-1` (2026-12-06 13:45 → 2026-12-08 10:00) | **5** |
| `0` (2026-12-08 10:01 →, fix applied) | **0** |

### Enabling condition

`/proc/driver/nvidia/params` on the affected boot:

```
PreserveVideoMemoryAllocations: 1
UseKernelSuspendNotifiers:      0     <-- driver refuses in-kernel suspend
```

With notifiers at `0` the driver *requires* userspace to drive suspend, so the
X11-oriented `nvidia-sleep.sh` runs — including `chvt 63`, which has no meaning
on a Wayland session (`fgconsole` fails: "Couldn't get a file descriptor
referring to the console"). `nvidia-drm.ko` itself already imports
`pm_vt_switch_required` and exports `nv_drm_suspend_resume`, i.e. the kernel
VT-handoff machinery exists; the userspace script is working around a path that
is switched off by configuration.

### The second half of the race: sessions are deliberately not frozen

Even with the teardown above, the race would be avoidable if user sessions were
frozen before the driver unregisters the device. NVIDIA ships a drop-in that
prevents exactly that, from `nvidia-kernel-common-595`:

`/lib/systemd/system/systemd-suspend.service.d/nvidia-suspend-nofreeze.conf`

```
# Systemd does not interact well with Xorg during system suspend when a kernel
# driver requests a VT switch because systemd freezes all userspace processes,
# including Xorg, before triggering kernel suspend. This deadlocks with the Xorg
# server, which can't respond to the request to switch VTs because it was frozen
# by systemd.
#
# For now, disable freeze on suspend.
[Service]
Environment = SYSTEMD_SLEEP_FREEZE_USER_SESSIONS=false
```

Effective configuration confirms it is active:

```
$ systemctl show systemd-suspend.service -p Environment
Environment=SYSTEMD_SLEEP_FREEZE_USER_SESSIONS=false
```

The rationale is Xorg-specific ("can't respond to the request to switch VTs").
On a pure Wayland session there is no Xorg-held VT to deadlock, yet the
workaround still applies unconditionally — so KWin stays alive and keeps
touching DRM while `nvidia-sleep.sh` removes the device underneath it. That is
the mechanism the NVIDIA forum reports identify as the trigger.

Note: upstream reports that overriding this back to `true` makes the *freeze*
succeed but does **not** fix resume, because the GPU state still does not come
back. It is an explanation, not the fix — see
[Upstream status](#upstream-status-not-a-kubuntu-bug).

---

## The fix

### Applied (driver-level, automatic at every boot)

`/etc/modprobe.d/nvidia-kernel-pm.conf`:

```
options nvidia NVreg_UseKernelSuspendNotifiers=1
options nvidia NVreg_PreserveVideoMemoryAllocations=1
options nvidia NVreg_TemporaryFilePath=/var
options nvidia_drm modeset=1
```

Live in the running kernel: `UseKernelSuspendNotifiers: 1`
(`/proc/driver/nvidia/params`).

### Not yet done — mask the hooks (only *after* one verified suspend)

```bash
sudo systemctl mask nvidia-suspend.service \
                    nvidia-resume.service \
                    nvidia-hibernate.service
```

**Order matters.** With `UseKernelSuspendNotifiers=0` and
`PreserveVideoMemoryAllocations=1`, the scripts are what save VRAM to `/var`.
Masking them before the notifier is active risks corruption or a failed resume
on an 8 GB card.

### Belt-and-braces guard (applied, **unvalidated**)

- `~/.local/bin/display-guard.sh`
- `~/.config/systemd/user/display-guard.{service,timer}` — enabled + active

Polls `/sys/power/suspend_stats/success` (world-readable; user units have no
`sleep.target` hook) every 15 s, keeps per-boot state in
`~/.local/state/display-guard/`, and acts only when the counter advances **and**
the kernel reports `dpms: Off` with `status: connected`. Never changes mode or
position.

**Caveat:** it has never fired, and it performs the same
`kscreen-doctor … enable` that demonstrably failed to change kernel state on the
affected boot. It may mask rather than fix. Do not treat it as a fix.

---

## What is NOT proven

- **No suspend has occurred since the fix was applied.**
  `suspend_stats/success = 0`; zero `PM: suspend entry` events this boot. The
  supporting evidence is the failure-count table above (5 → 0) — suggestive,
  not conclusive, because a boot without a suspend never exercises the path.
- **The guard's resume branch has never executed.** With the counter at 0 there
  is no lower value to seed, so it first runs for real on the next suspend.
- **Layout drifted** at 10:31 on 2026-12-08: HDMI-A-4 moved from `1920,0` to
  `0,0` and eDP-1 to `2649,410`. Unrelated to suspend, unexplained.

### The one test that resolves it

Suspend and resume once, then:

```bash
nvidia-smi --query-gpu=display_active --format=csv     # want: Enabled
journalctl --user -t display-guard --since '-5 min'    # did the guard act?
```

- Display survives **and** the guard stays silent → the driver-level fix is real;
  proceed to masking.
- The guard logs a re-apply → the driver fix is insufficient; mask the hooks,
  then investigate further.

---

## Workarounds, ranked by confidence

| Option | Confidence | Notes |
|---|---|---|
| Reboot | **High** | observed repeatedly; re-registers the DRM device and resets KWin |
| `kwin_wayland --replace` | Medium | worked once; can black-screen, so have a TTY ready |
| `kscreen-doctor output.HDMI-A-4.enable` | **Low** | "succeeds" while kernel stays `dpms=Off` |
| `display-guard.timer` | **Untested** | never fired |

### Do not do this

Changing the **mode** of a healthy external output with `kscreen-doctor` on this
setup takes it down. During this investigation
`kscreen-doctor output.HDMI-A-4.mode.1920x1080@60` on a working 4K output
dropped it to `disabled`/`Off`, and neither re-enable nor an off/on toggle
restored it; only a compositor restart did. Liveness is already answerable from
`nvidia-smi` and the sysfs `dpms`/`enabled` attributes — do not probe by
reconfiguring.

---

## Ruled out

| Hypothesis | Why rejected |
|---|---|
| Cable / monitor fault | EDID reads (Dell AW3225QF), `status: connected`, `Display Attached: Yes` |
| Cross-GPU present failure | i915 render + NVIDIA scanout was suspected, but the output was already disabled by the teardown before any present was attempted |
| Another compositor / DRM lease holder | no `waydroid`/gamescope on the card; no other holder found |
| `ac-hold.sh` / AC flapping | power-profile debouncer only; no display/DRM interaction |
| Masking the nvidia services alone | would strip VRAM preservation while `UseKernelSuspendNotifiers=0` |

---

## Upstream status: not a Kubuntu bug

The bug is **not Kubuntu-specific and not a KWin bug**. It reproduces across
distributions, desktop versions, driver branches and even compositors, and its
two ingredients are both NVIDIA-shipped.

### Known upstream — and the fix is already proposed

**The same fix proposed in this document has already been reported upstream,
on Kubuntu 26.04, four months before this investigation.**

[Launchpad #2147660](https://bugs.launchpad.net/ubuntu/+source/nvidia-graphics-drivers-595/+bug/2147660)
(dhabyx, 2026-08-10) — Kubuntu 26.04, kernel 7.0.0-29, driver 595.84, GTX 1650
Mobile — reaches the same configuration:

> I instead set `options nvidia NVreg_UseKernelSuspendNotifiers=1` and disabled
> the /proc suspend/resume/hibernate units. […]
> An instrumented S3 deep cycle used `nv_pm_notifier`, did not invoke
> `nvidia-sleep.sh` or change VT, did not log the KWin atomic EACCES, and
> resumed Plasma successfully.

That is stronger evidence than this document has: they **instrumented** the
path and confirmed `nv_pm_notifier` ran, the script did not, and the VT switch
did not happen. Their conclusion is that packaging should enable the notifier
for the **open** module and not ship/enable the `/proc` + VT + no-freeze
machinery in that mode.

[GitHub NVIDIA/open-gpu-kernel-modules#1378](https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1378)
(Sep 2026, still open, titled *"kwin_wayland permanently loses its output (black
screen)"*) is the main thread. It establishes:

- **Not open-module-specific** — the author ran the required comparison and the
  proprietary driver fails identically.
- **Not KWin-specific** — samacleese reproduces it on **labwc/wlroots**, with
  the same `Atomic commit failed: Permission denied` / `Failed to disable CRTC
  63` signature.
- The failure is **intermittent**, and once the compositor is in the failed
  state every later rescan fails the same way; a physical cable replug and a
  monitor power cycle do **not** recover it, while a VT switch sometimes does.

An earlier userspace workaround is also published there (lumanlight's gist),
which is closer to the correct recovery than `kscreen-doctor`:

```
echo detect > /sys/class/drm/<connector>/status
udevadm trigger --action=change --subsystem-match=drm
```

Both steps are required — the first rebuilds the kernel mode list from EDID,
the second makes the compositor re-read connector modes. That is a better
trigger than `display-guard.sh` currently uses and should be adopted.

### Conflicting evidence on the fix — read before relying on it

The two reports disagree about whether `UseKernelSuspendNotifiers=1` helps:

| Source | Hardware / OS | Result |
|---|---|---|
| Launchpad #2147660 | GTX 1650 Mobile, Kubuntu 26.04, 595.84 | **worked**; instrumented `nv_pm_notifier` |
| GitHub #1378 | RTX 3070, Ubuntu 24.04.5, 595.84 / 595.91.07 | **made it worse** — 1 of 2 suspends hard-hung |

The #1378 author measured "16 of 16 suspends resumed" on the default `/proc`
path versus a forced power-off with the notifier path, concluding the notifier
"turns a recoverable display bug into a hard hang" **on that configuration**.

Neither tested this machine's combination (RTX 2070 SUPER Max-Q, kernel
7.0.0-44, driver 595.112.07). So the fix in this document is **supported by one
upstream report and contradicted by another**, and its safety here is not
established. Treat a first suspend after this change as a test that may require
a forced power-off, and do not leave unsaved work. If the machine hangs on
suspend entry, remove `/etc/modprobe.d/nvidia-kernel-pm.conf`, update the
initramfs and reboot.

### Not Kubuntu packaging

| Component | Provenance | Distro patching |
|---|---|---|
| `nvidia-sleep.sh`, `nvidia-suspend.service` | `nvidia-kernel-common-595` (**NVIDIA's own** `.run` installer, repackaged) | none of the logic is Ubuntu's |
| `nvidia-suspend-nofreeze.conf` | `nvidia-kernel-common-595` (**NVIDIA's own**) | none |
| KWin `6.6.7` | `kwin-wayland 4:6.6.7-0ubuntu0.1` | Ubuntu carries only `relax-plasma-internal-build-deps.patch` plus upstream backports; no DRM/output patches |

The only Ubuntu-specific DRM patch found in the changelog,
`fix-drm-open-fallback-to-logind-fd.patch` (6.6.3), addresses the **SDDM
greeter** failing to open `/dev/dri/card*` during session switch — the same
family of symptom, but a different bug, and already superseded.

### Reproduced upstream on other distros

| Report | Distro / compositor | GPU / driver |
|---|---|---|
| GitHub #1378 author | Ubuntu 24.04.5 / KWin | RTX 3070, 595.84 & 595.91.07 |
| GitHub #1378 (samacleese) | Ubuntu 26.04 Budgie / **labwc-wlroots** | RTX 4060, 595.99.02 |
| NVIDIA forum | PikaOS 4 (Debian sid) / KWin | RTX 5080, 595.71.05 |
| NVIDIA forum | Fedora 44 / KWin | RTX 3070 Ti, 610.43.03 |
| Launchpad #2147660 | Kubuntu 26.04 / KWin | GTX 1650 Mobile, 595.84 |

The labwc report is the important one: it rules out KWin as the culprit. The
common factor is `nvidia-sleep.sh`'s unconditional `chvt 63` plus the DRM-master
handoff at resume, shared by every compositor.

### Who owns the fix

1. **NVIDIA** — `nvidia-sleep.sh` and the `nofreeze` drop-in are theirs. The
   drop-in's X11 rationale does not hold on Wayland; gating it on Xorg, or
   skipping the teardown when a Wayland compositor owns the device, would remove
   the race for everyone. No NVIDIA response in #1378 as of the last activity.
2. **Compositors** — KWin and wlroots both commit "no outputs" permanently for a
   transient `EPERM`. KWin has no fix as of 6.6.7; wlroots logs the same.
3. **Distribution / packaging** — the actionable venue, and already filed:
   Launchpad #2147660 asks specifically that `nvidia-driver-595-open` enable the
   notifier and not enable the `/proc` + VT units. That is a packaging change,
   not a code change, and is the most likely place for this to actually land.

### Unconfirmed lead from upstream

The RTX 5080 report also observes KWin failing to open `/dev/dri/card2` with
`Device or resource busy` **at boot**, suggesting a pre-existing DRM contention
issue independent of the sleep path. This machine shows the same
`atomic commit failed: Device or resource busy` messages during normal use, but
no boot-time card2 failure has been confirmed here. Worth checking if the
problem persists after the suspend fix is verified.

---

## Revision history

- **2026-12-08** — root cause established; `NVreg_UseKernelSuspendNotifiers=1`
  applied; `display-guard` added (unvalidated). Suspend/resume verification
  outstanding.
- **2026-12-08 (later)** — upstream search. The same fix is already proposed on
  Launchpad #2147660 (Kubuntu 26.04) with instrumented evidence, and the wider
  failure is tracked in NVIDIA/open-gpu-kernel-modules#1378, including a report
  that the notifier path caused a hard hang on different hardware. The fix is
  therefore *previously proposed*, and *disputed*, not novel. Added the upstream
  status section and the conflicting-evidence warning above the test procedure.
