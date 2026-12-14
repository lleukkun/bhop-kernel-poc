#!/bin/sh
# Weston on the OS kernel, with no screen (user/weston.sh puts it in the
# tree): it starts and makes its socket, weston-simple-shm draws frames
# through it for three seconds (counted in its protocol log: the frame
# callbacks Weston answers), so does wlbunny (it counts them itself), Weston quits on SIGTERM, and every page comes
# back; then on the screen, through its drm backend. Skipped when the
# tree has no Weston.
set -u
cd "$(dirname "$0")/.."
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
printf '%s\n' 'wl wlbunny 3'
sleep 6
printf '%s\n' 'kill %1; wait'
sleep 2
printf '%s\n' 'grep -e "enabled with" -e "kiosk-shell" -e "caught signal" /tmp/weston.log'
printf '%s\n' 'rm -rf /tmp/weston.log /run/user'
sleep 1
printf '%s\n' 'exit' 'exit'
sleep 1
printf '%s\n' 'mem' 'halt'
sleep 1
} | NIC=none timeout 90 ./os-run.sh 2>&1 | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r' > "$out"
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
bunny=$(sed -n 's/^wlbunny: \([0-9]*\) frames in [0-9]* ms$/\1/p' "$out" | head -1)
if [ -n "$bunny" ] && [ "$bunny" -ge 30 ]; then
    echo "ok    wlbunny (BunnyHopper's own Wayland client): $bunny frames in 3 s"
else
    echo "FAIL  wlbunny: ${bunny:-no} frames"; status=1
fi
check 'caught signal 15'
first=$(grep '^memory:' "$out" | head -1)
last=$(grep '^memory:' "$out" | tail -1)
if [ -n "$first" ] && [ "$first" = "$last" ]; then echo "ok    no memory lost: $last"; else echo "FAIL  memory: $first / $last"; status=1; fi

# On the screen: Weston's drm backend on the Bochs display (/dev/dri/card0),
# weston-simple-shm fullscreen in its kiosk shell, then the text screen
# back once Weston is gone.
# Then weston-clickdot gets a click and two keys, given as QEMU's PS/2
# mouse and keyboard would: through /dev/input (evdev), libinput and
# Weston, to the client (its protocol log).
tests/os-screenshot.py 'raw:ash' 'raw:weston-drm --log=/tmp/weston.log &' 'shot:10:os-weston-drm-empty' \
    'raw:wl weston-simple-shm &' 'shot:4:os-weston-drm' 'raw:kill %2' \
    'raw:WAYLAND_DEBUG=1 wl weston-clickdot 2> /tmp/c.log &' 'shot:5:os-weston-clickdot' \
    'mon:mouse_move 60 40' 'mon:mouse_button 1' 'mon:mouse_button 0' 'mon:sendkey h' 'mon:sendkey i' \
    'shot:2:os-weston-clicked' 'raw:kill %1' 'shot:3:os-weston-drm-after' \
    'raw:for w in keymap key; do echo "events: $w $(grep -c "wl_keyboard@[0-9]*[.]$w(" /tmp/c.log)"; done; echo "events: button $(grep -c "wl_pointer@[0-9]*[.]button(" /tmp/c.log)"' \
    'raw:grep -i -e "is a keyboard" -e "is a pointer" /tmp/weston.log' > /dev/null 2>&1
events() { tr -d '\r' < build/os-serial.txt | sed -n "s/^events: $1 \([0-9]*\)\$/\1/p" | head -1; }
if [ "$(events keymap)" = 1 ] && [ "$(events key)" = 4 ] && [ "$(events button)" = 2 ]; then
    echo "ok    weston-clickdot: a keymap, 2 keys down and up, a click, from /dev/input"
else
    echo "FAIL  weston-clickdot's input: $(grep -a '^events:' build/os-serial.txt | tr '\n' ' ')"; status=1
fi
for d in 'AT Translated Set 2 keyboard: device is a keyboard' 'ImPS/2 Generic Wheel Mouse: device is a pointer'; do
    if grep -qaF -- "$d" build/os-serial.txt; then echo "ok    libinput: $d"; else echo "FAIL  libinput: $d"; status=1; fi
done
# The desktop shell: its panel's launcher clicked starts weston-terminal,
# with ash in a pseudo-terminal; a command typed there runs.
tests/os-screenshot.py 'raw:ash' 'raw:weston-desktop --log=/tmp/weston.log &' 'shot:12:os-weston-desktop' \
    'mon:mouse_move -1500 -1500' 'mon:mouse_move -1500 -1500' 'mon:mouse_move 10 8' \
    'mon:mouse_button 1' 'mon:mouse_button 0' 'shot:8:os-weston-terminal' \
    'mon:sendkey e' 'mon:sendkey c' 'mon:sendkey h' 'mon:sendkey o' 'mon:sendkey spc' 'mon:sendkey o' 'mon:sendkey k' 'mon:sendkey spc' 'mon:sendkey shift-dot' 'mon:sendkey slash' 'mon:sendkey t' 'mon:sendkey m' 'mon:sendkey p' 'mon:sendkey slash' 'mon:sendkey t' 'mon:sendkey y' 'mon:sendkey p' 'mon:sendkey e' 'mon:sendkey d' 'mon:sendkey ret' \
    'shot:2:os-weston-typed' 'raw:kill %1' 'shot:3:os-weston-desktop-after' 'raw:echo "typed: $(cat /tmp/typed)"' > /dev/null 2>&1
if tr -d '\r' < build/os-serial.txt | grep -qx 'typed: ok'; then
    echo "ok    the desktop shell: weston-terminal from its panel, a command typed into ash there"
else
    echo "FAIL  the desktop shell's terminal: $(tr -d '\r' < build/os-serial.txt | grep -a '^typed:')"; status=1
fi
shot() {                        # a screenshot's size and how many colours it has
    python3 -I - "build/$1.png" <<'PY'
import struct, sys, zlib
data = open(sys.argv[1], 'rb').read()
w, h = struct.unpack('>II', data[16:24])
at, idat = 8, b''
while at < len(data):
    n, = struct.unpack('>I', data[at:at + 4])
    if data[at + 4:at + 8] == b'IDAT':
        idat += data[at + 8:at + 8 + n]
    at += 12 + n
raw = zlib.decompress(idat)
row = 1 + 3 * w
colours = {raw[y * row + 1 + 3 * x:y * row + 4 + 3 * x] for y in range(0, h, 4) for x in range(0, w, 4)}
print(f'{w}x{h} {len(colours)}')
PY
}
set -- $(shot os-weston-drm)
if [ "${1:-}" = 1024x768 ] && [ "${2:-0}" -ge 1000 ]; then
    echo "ok    weston-simple-shm on the screen through the drm backend ($2 colours)"
else
    echo "FAIL  weston on the screen: ${1:-no screenshot} ${2:-}"; status=1
fi
set -- $(shot os-weston-drm-after)
if [ "${1:-}" = 720x400 ]; then echo "ok    the text screen back after Weston"; else echo "FAIL  after Weston: ${1:-no screenshot}"; status=1; fi
exit $status
