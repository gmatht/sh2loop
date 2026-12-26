#!/bin/sh
# Re-assert zram swap. Intended to run from root's crontab (*/10) or at boot,
# because /dev/zram0 does not survive a reboot: zram is a module-loaded device,
# not a block device backed by anything persistent.
#
# This is machine state, not repo state — install it where the box's other
# guards live, and re-install after any rebuild that loses /etc/cron.d.

Z=/usr/local/sbin/setup-zram.sh

if [ ! -x "$Z" ]; then
    logger -t setup-zram "missing $Z"
    exit 1
fi

if /sbin/swapon --show=NAME --noheadings 2>/dev/null | command grep -qx /dev/zram0; then
    exit 0
fi

logger -t setup-zram "zram not active, recreating"
"$Z" >>/var/log/setup-zram.log 2>&1
