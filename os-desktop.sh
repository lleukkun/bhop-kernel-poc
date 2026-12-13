#!/bin/sh
# Boots the OS straight into Weston's desktop, behind the splash screen,
# in a window: 8 GiB, Firefox's disk (user/firefox.sh) as hda if it is
# built. MEM, DISK and the rest of os-run.sh's settings still apply; extra
# arguments go to QEMU.
cd "$(dirname "$0")"
if [ -z "${DISK:-}" ] && [ -f build/firefox.img ]; then export DISK=build/firefox.img; fi
MEM=${MEM:-8G} INIT=/bin/desktop KARGS="splash${KARGS:+ $KARGS}" exec ./os-run.sh -display gtk "$@"
