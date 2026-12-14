#!/bin/sh
# Boots the OS straight into Weston's desktop, behind the splash screen,
# in a window: 8 GiB, Firefox's disk (user/firefox.sh) as hda and the
# compiler's (user/toolchain.sh) as hdb, if they are built, and a sound
# card played through this machine's PulseAudio (AUDIO=pa; AUDIO=none for
# none). MEM, DISK and the rest of os-run.sh's settings still apply; extra
# arguments go to QEMU.
cd "$(dirname "$0")"
if [ -z "${DISK:-}" ] && [ -f build/firefox.img ]; then export DISK=build/firefox.img; fi
if [ -z "${DISK2:-}" ] && [ -f build/toolchain.img ]; then export DISK2=build/toolchain.img; fi
if [ "${AUDIO:-pa}" = none ]; then unset AUDIO; else export AUDIO=${AUDIO:-pa}; fi
MEM=${MEM:-8G} INIT=/bin/desktop KARGS="splash${KARGS:+ $KARGS}" exec ./os-run.sh -display gtk "$@"
