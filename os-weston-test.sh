#!/bin/sh
# Weston on the OS kernel, with no screen (user/weston.sh puts it in the
# tree): it starts and makes its socket, weston-simple-shm draws frames
# through it for three seconds (counted in its protocol log: the frame
# callbacks Weston answers), Weston quits on SIGTERM, and every page comes
# back. Skipped when the tree has no Weston.
set -u
cd "$(dirname "$0")"
if [ ! -x build/root/usr/bin/weston ]; then
    echo "skip  weston: not in build/root (user/weston.sh)"
    exit 0
fi
out=$(mktemp)
trap 'rm -f "$out"' EXIT
{
sleep 3
printf '%s\n' 'ash'
sleep 1
printf '%s\n' 'weston-headless --log=/tmp/weston.log &'
sleep 8
printf '%s\n' 'ls /run/user/0'
printf '%s\n' 'WAYLAND_DEBUG=1 timeout 3 wl weston-simple-shm 2>&1 | grep -c "wl_callback.*done" | sed "s/^/frames: /"'
sleep 6
printf '%s\n' 'kill %1; wait'
sleep 2
printf '%s\n' 'grep -e "enabled with" -e "kiosk-shell" -e "caught signal" /tmp/weston.log'
printf '%s\n' 'rm -rf /tmp/weston.log /run'
sleep 1
printf '%s\n' 'exit' 'exit'
sleep 1
printf '%s\n' 'mem' 'halt'
sleep 1
} | timeout 90 ./os-run.sh 2>&1 | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r' > "$out"
status=0
check() {
    if grep -qF -- "$1" "$out"; then echo "ok    $1"; else echo "FAIL  $1"; status=1; fi
}
check "Output 'headless' enabled with head(s) headless"
check "Loading module '/usr/lib/x86_64-linux-gnu/weston/kiosk-shell.so'"
check 'wayland-0.lock'
frames=$(sed -n 's/^frames: \([0-9]*\)$/\1/p' "$out" | head -1)
if [ -n "$frames" ] && [ "$frames" -ge 30 ]; then
    echo "ok    weston-simple-shm: $frames frames in 3 s"
else
    echo "FAIL  weston-simple-shm: ${frames:-no} frames"; status=1
fi
check 'caught signal 15'
first=$(grep '^memory:' "$out" | head -1)
last=$(grep '^memory:' "$out" | tail -1)
if [ -n "$first" ] && [ "$first" = "$last" ]; then echo "ok    no memory lost: $last"; else echo "FAIL  memory: $first / $last"; status=1; fi
exit $status
