#!/bin/sh
# Weston on the Raspberry Pi's OS kernel (ARCH=arm64 user/weston.sh puts it
# in the tree), as tests/os-weston-test.sh has it on the PC: with no
# screen, it starts and makes its socket, weston-simple-shm draws frames
# through it for three seconds (the frame callbacks Weston answers, in its
# protocol log), so does wlbunny (it counts them itself), and Weston quits
# on SIGTERM; then on the screen, the firmware's framebuffer, through its
# drm backend (the card found by libudev in /sys): weston-simple-shm
# fullscreen in its kiosk shell, weston-clickdot given a click and two
# keys by QEMU's USB mouse and keyboard (through /dev/input, libinput and
# Weston, to the client), and the text screen back after; then its
# desktop shell, whose panel's launcher, clicked, starts weston-terminal,
# where a command typed runs. Skipped when the tree has no Weston.
set -u
cd "$(dirname "$0")/.."
if [ ! -x build/arm64/root/usr/bin/weston ]; then
    echo "skip  arm64 weston: not in build/arm64/root (ARCH=arm64 user/weston.sh)"
    exit 0
fi
qemu=${QEMU_AARCH64:-build/qemu/bin/qemu-system-aarch64}
mem=${MEM:-8G}                  # the OS kernel's RAM: 8 GiB, past 4 GiB (tools/build-qemu.sh's QEMU)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
status=0
mkfifo "$work/in" "$work/mon.in" "$work/mon.out"
timeout 300 "$qemu" -M raspi4b -m "$mem" -kernel build/arm64/os.elf -serial stdio -display none \
    -semihosting -no-reboot -device usb-kbd -device usb-mouse \
    -monitor pipe:"$work/mon" < "$work/in" > "$work/raw" 2>&1 &
qemu_pid=$!
cat "$work/mon.out" > "$work/mon.log" &
exec 3> "$work/in" 4> "$work/mon.in"
until_seen() {                                       # until $1 is in the output $2 times, or a minute
    waited=0
    until [ "$(grep -c -- "$1" "$work/raw")" -ge "$2" ] || [ $waited -ge 120 ]; do sleep 0.5; waited=$((waited + 1)); done
}
# A screenshot: QEMU's, as PPM, once it is written whole.
shot() {
    printf 'screendump %s\n' "$work/$1.ppm" >&4
    waited=0
    until [ -s "$work/$1.ppm" ] || [ $waited -ge 20 ]; do sleep 0.5; waited=$((waited + 1)); done
    sleep 1
}
keys() {
    for k in "$@"; do
        printf 'sendkey %s\n' "$k" >&4
        sleep 0.2
    done
}
# A click where the mouse is moved to: as long as a real one, as libinput
# takes a press and release closer together for a bounce.
click() {
    printf 'mouse_move %s %s\n' "$1" "$2" >&4
    sleep 0.3
    printf 'mouse_button 1\n' >&4
    sleep 0.2
    printf 'mouse_button 0\n' >&4
}
up='n=0; until [ -S /run/user/0/wayland-0 ] || [ $n -ge 300 ]; do sleep 0.1; n=$((n + 1)); done'
until_seen '~ #' 1
printf '%s\n' 'weston-headless --log=/tmp/weston.log &' >&3
printf '%s; echo HEADLESS-UP; ls /run/user/0\n' "$up" >&3
until_seen HEADLESS-UP 2
printf '%s\n' 'WAYLAND_DEBUG=1 timeout 3 wl weston-simple-shm 2>&1 | grep -c "wl_callback.*done" | sed "s/^/frames: /"' >&3
until_seen '^frames: ' 1
printf '%s\n' 'wl wlbunny 3' >&3
until_seen '^wlbunny: ' 1
printf '%s\n' 'kill %1; wait; grep -e "enabled with" -e "kiosk-shell" -e "caught signal" /tmp/weston.log; rm -rf /tmp/weston.log /run/user; echo HEADLESS-DONE' >&3
until_seen HEADLESS-DONE 2

# On the screen.
printf '%s\n' 'weston-drm --log=/tmp/weston.log &' >&3
printf '%s; echo DRM-UP\n' "$up" >&3
until_seen DRM-UP 2
printf '%s\n' 'wl weston-simple-shm &' >&3
sleep 4
shot drm
printf '%s\n' 'kill %2; WAYLAND_DEBUG=1 wl weston-clickdot 2> /tmp/c.log &' >&3
printf '%s\n' 'n=0; until grep -q "wl_pointer@[0-9]*[.]enter" /tmp/c.log || [ $n -ge 300 ]; do sleep 0.1; n=$((n + 1)); done; echo CLICKDOT-UP' >&3
until_seen CLICKDOT-UP 2
sleep 1
click 60 40
sleep 1
keys h i
sleep 2
printf '%s\n' 'kill %1; wait; echo DRM-DONE' >&3
until_seen DRM-DONE 2
sleep 2
shot after
printf '%s\n' 'for w in keymap key; do echo "events: $w $(grep -c "wl_keyboard@[0-9]*[.]$w(" /tmp/c.log)"; done; echo "events: button $(grep -c "wl_pointer@[0-9]*[.]button(" /tmp/c.log)"' >&3
printf '%s\n' 'grep -i -e "is a keyboard" -e "is a pointer" /tmp/weston.log; rm -rf /tmp/weston.log /run/user' >&3

# The desktop shell: its panel's terminal launcher, clicked; a command
# typed into the terminal's ash.
printf '%s\n' 'weston-desktop --log=/tmp/weston.log &' >&3
printf '%s; echo DESKTOP-UP\n' "$up" >&3
until_seen DESKTOP-UP 2
sleep 4
printf 'mouse_move -1500 -1500\nmouse_move -1500 -1500\n' >&4
sleep 0.5
click 10 8
sleep 6
keys e c h o spc o k spc shift-dot slash t m p slash t y p e d ret
sleep 2
shot desktop
printf '%s\n' 'kill %1; wait; echo "typed: $(cat /tmp/typed)"' >&3
until_seen '^typed:' 1
printf 'exit\n' >&3
sleep 2
printf 'mem\nhalt\n' >&3
exec 3>&- 4>&-
wait $qemu_pid
sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' "$work/raw" | tr -d '\r' > "$work/out"
check() {
    if grep -qF -- "$1" "$work/out"; then echo "ok    arm64 weston: $1"; else echo "FAIL  arm64 weston: $1"; status=1; fi
}
check "Output 'headless' enabled with head(s) headless"
check "Loading module '/usr/lib/aarch64-linux-gnu/weston/kiosk-shell.so'"
check 'wayland-0.lock'
frames=$(sed -n 's/^frames: \([0-9]*\)$/\1/p' "$work/out" | head -1)
if [ -n "$frames" ] && [ "$frames" -ge 30 ]; then
    echo "ok    arm64 weston: weston-simple-shm, $frames frames in 3 s"
else
    echo "FAIL  arm64 weston: weston-simple-shm, ${frames:-no} frames"; status=1
fi
bunny=$(sed -n 's/^wlbunny: \([0-9]*\) frames in [0-9]* ms$/\1/p' "$work/out" | head -1)
if [ ! -x build/arm64/root/bin/wlbunny ]; then
    echo "skip  arm64 weston: wlbunny (the tree was built without BHOPC)"
elif [ -n "$bunny" ] && [ "$bunny" -ge 30 ]; then
    echo "ok    arm64 weston: wlbunny (BunnyHopper's own Wayland client), $bunny frames in 3 s"
else
    echo "FAIL  arm64 weston: wlbunny, ${bunny:-no} frames"; status=1
fi
check 'caught signal 15'
events() { sed -n "s/^events: $1 \([0-9]*\)\$/\1/p" "$work/out" | head -1; }
if [ "$(events keymap)" = 1 ] && [ "$(events key)" = 4 ] && [ "$(events button)" = 2 ]; then
    echo "ok    arm64 weston: weston-clickdot, a keymap, 2 keys down and up, a click, from USB through /dev/input"
else
    echo "FAIL  arm64 weston: weston-clickdot's input: $(grep '^events:' "$work/out" | tr '\n' ' ')"; status=1
fi
check 'device is a keyboard'
check 'device is a pointer'
if grep -qx 'typed: ok' "$work/out"; then
    echo "ok    arm64 weston: the desktop shell, weston-terminal from its panel, a command typed into ash there"
else
    echo "FAIL  arm64 weston: the desktop shell's terminal: $(grep '^typed:' "$work/out")"; status=1
fi
# A screenshot's size and how many colours it has (every 4th pixel's).
colours() {
    python3 -I - "$work/$1.ppm" <<'PY'
import sys
data = open(sys.argv[1], 'rb').read()
fields, at = [], 0
while len(fields) < 4:
    while data[at:at + 1].isspace(): at += 1
    end = at
    while not data[end:end + 1].isspace(): end += 1
    fields.append(data[at:end]); at = end
at += 1
w, h = int(fields[1]), int(fields[2])
px = data[at:]
colours = {px[3 * (y * w + x):3 * (y * w + x) + 3] for y in range(0, h, 4) for x in range(0, w, 4)}
print(f'{w}x{h} {len(colours)}')
PY
}
set -- $(colours drm 2>/dev/null)
if [ "${2:-0}" -ge 1000 ]; then
    echo "ok    arm64 weston: weston-simple-shm on the screen through the drm backend (${1:-}, $2 colours)"
else
    echo "FAIL  arm64 weston: on the screen: ${1:-no screenshot} ${2:-}"; status=1
fi
set -- $(colours after 2>/dev/null)
if [ -n "${2:-}" ] && [ "$2" -le 16 ]; then
    echo "ok    arm64 weston: the text screen back after Weston ($2 colours)"
else
    echo "FAIL  arm64 weston: after Weston: ${1:-no screenshot} ${2:-}"; status=1
fi
set -- $(colours desktop 2>/dev/null)
if [ "${2:-0}" -ge 50 ]; then
    echo "ok    arm64 weston: the desktop on the screen (${1:-}, $2 colours)"
else
    echo "FAIL  arm64 weston: the desktop: ${1:-no screenshot} ${2:-}"; status=1
fi
exit $status
