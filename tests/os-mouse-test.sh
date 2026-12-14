#!/bin/sh
# Boots the OS kernel, runs user/evtest on the PS/2 mouse, and moves it and
# turns its wheel through QEMU's monitor: the mouse is an IntelliMouse
# (four-byte packets), its event device says it has a wheel, and the
# wheel's turns come as REL_WHEEL, up positive. Needs build/os.bin and
# build/root.
set -u
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sock="$work/mon.sock"
{
    sleep 3
    printf 'evtest /dev/input/event1 4\n'
    sleep 2
    python3 - "$sock" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
s.recv(65536)
for c in ['mouse_move 5 0', 'mouse_move 0 0 1', 'mouse_move 0 0 -1']:
    s.sendall((c + '\n').encode())
    time.sleep(0.3)
    s.recv(65536)
PY
    sleep 4
    printf 'halt\n'
} | NIC=none timeout 40 ./os-run.sh -monitor "unix:$sock,server,nowait" 2>&1 | tr -d '\r' > "$work/out"
status=0
check() {
    if grep -aqF -- "$2" "$work/out"; then printf 'ok    mouse: %s\n' "$1"
    else printf 'FAIL  mouse: %s\n' "$1"; status=1; fi
}
check 'a wheel mouse' '"ImPS/2 Generic Wheel Mouse"'
check 'its event device has a wheel' 'rel x 1 y 1 wheel 1'
check 'it moves' 'evtest: type 2 code 0 value 5'
check 'its wheel turns up' 'evtest: type 2 code 8 value 1'
check 'and down' 'evtest: type 2 code 8 value -1'
exit $status
