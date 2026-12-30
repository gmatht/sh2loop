#!/bin/sh
# zram swap for this box — 32 GiB virtual swap, zstd.
#
# Run once as root (or via the systemd unit below). Idempotent: re-running
# re-creates the device if absent and leaves an active one alone.
#
# Why zram and not a bigger swapfile: the OOM of 2026-12-10 was a freebuff child
# (`corro`) at 11.7 GB anon on a 62 GB box whose only swap was 512 MB and
# exhausted (`Free swap = 204kB`). Anon memory is unevictable without swap.
# The data in question is machine-generated text repeated across 14.9M lines and
# compresses to 1.4% at zstd -3, so an 11.7 GB overflow costs ~164 MB of zram.
#
# Why 32 GiB and not 8: this is a *virtual* size. zram allocates from RAM only as
# pages are actually written and compressed, so an idle 32 GiB zram costs ~0 and
# a swap device with no backing store cannot thrash. The cap that matters is
# `mem_limit` below, which bounds the real RAM zram may consume. Worst case (all
# data incompressible, ~2:1 or worse) it fills mem_limit and the box falls back
# to today's behaviour — a cgroup-scoped or global OOM — rather than degrading.
#
# mem_limit is set to 15 GiB, not the whole 32 GiB: zram memory is unreclaimable
# and sits on top of ~45 GB of page cache. On a 62 GB box, 15 GiB is the most
# that can be taken without starving the running workloads. It is written to
# /sys/block/zram0/mem_limit — util-linux 2.41.3's zramctl has no --mem-limit.
#
# PRIORITY: zram (100) is used before the swapfile (-1) so compression is
# preferred over the nvme write path.
set -eu

SIZE=32G
MEMLIMIT=15G
ALGO=zstd
PRIO=100

# --- ensure the module is loaded (it is not in /proc/modules on boot) ----------
if [ ! -e /sys/block/zram0 ]; then
    modprobe zram num_devices=1
fi

DEV=/dev/zram0
if ! zramctl "$DEV" >/dev/null 2>&1 || [ -z "$(zramctl "$DEV" 2>/dev/null | tail -n +2)" ]; then
    zramctl --find --size "$SIZE" --algorithm "$ALGO"
else
    # An existing device: reconfigure, which is only possible while not in use.
    if swaplist=$(/sbin/swapon --show=NAME --noheadings 2>/dev/null) && \
       printf '%s\n' "$swaplist" | command grep -qx "$DEV"; then
        echo "zram already active as swap:"
        cat /proc/swaps
        exit 0
    fi
    zramctl --reset "$DEV"
    zramctl --size "$SIZE" --algorithm "$ALGO" "$DEV"
fi

# --- activate -----------------------------------------------------------------
if ! /sbin/swapon --show=NAME --noheadings 2>/dev/null | command grep -qx "$DEV"; then
    mkswap "$DEV" >/dev/null
    /sbin/swapon --priority "$PRIO" "$DEV"
fi

# mem_limit must be set before swap is in use (the attribute is only writable
# while the device has no backing store attached).
if [ -w "/sys/block/$(basename "$DEV")/mem_limit" ]; then
    printf '%s' "$MEMLIMIT" > "/sys/block/$(basename "$DEV")/mem_limit"
fi

echo "--- /proc/swaps"
cat /proc/swaps
echo "--- zramctl"
zramctl
echo "--- swap accounting (needed for memory.swap.max to enforce limits)"
if [ -e /sys/fs/cgroup/memory.swap.max ]; then
    echo "swap accounting: ENABLED"
else
    echo "swap accounting: DISABLED (add swapaccount=1 to the kernel cmdline)"
fi
