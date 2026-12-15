#!/bin/sh
# Boots the first kernel built for AArch64 (ARCH=arm64 ./build.sh) on QEMU's
# Raspberry Pi 4B, as its ELF and as kernel8.img, the flat image a Pi's
# firmware loads, and checks what it says on the serial line and that it
# ends through semihosting with status 33. Only one greeting: the other
# three cores park. Then the OS kernel's bring-up (src/pi.bhop, KERNEL=pi):
# the GIC and the generic timer's tick, RAM from the firmware, and
# user/hello.c for AArch64 musl at EL0: its arguments, environment, brk and
# mmap (pages made when first touched) and exit status. Then the OS kernel
# itself (KERNEL=os, its tree from ARCH=arm64 user/build.sh in the image):
# busybox's shell, and in it the test programs, a pipe and a signal handler,
# mode setting on the firmware's framebuffer (user/kms.c), and an SD card
# with ext2 on it, mounted, read and written (e2fsck and debugfs check it
# after); glibc's dynamic programs, and zsh, from Ubuntu's arm64 packages
# (tools/arm64-debs.lock); BunnyHopper's own programs, bhello, bsh and
# capture, if the tree was built with BHOPC; and USB on the DWC2 controller,
# through the hub QEMU puts on its port: a keyboard and a mouse, a stick
# read and written, one unplugged and a mouse plugged in; a USB speaker
# playing user/tone's sine waves, recorded and checked as
# tests/os-sound-test.sh does, and one more through PulseAudio if the tree
# has it (ARCH=arm64 user/pulse.sh). Then the network, on a USB Ethernet
# adapter. Needs mkfs.ext2, sfdisk, e2fsck, debugfs, curl and python3, and
# qemu-system-aarch64 9.0 or later (raspi4b): tools/build-qemu.sh builds one
# into build/qemu, or set QEMU_AARCH64.
set -u
cd "$(dirname "$0")/.."
qemu=${QEMU_AARCH64:-build/qemu/bin/qemu-system-aarch64}
mem=${MEM:-8G}                  # the OS kernel's RAM: 8 GiB, past 4 GiB (tools/build-qemu.sh's QEMU)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
status=0
for image in kernel.elf kernel8.img; do
    timeout 30 "$qemu" -M raspi4b -kernel "build/arm64/$image" -serial stdio -display none \
        -semihosting -no-reboot > "$work/raw" 2>&1
    code=$?
    tr -d '\r' < "$work/raw" > "$work/out"
    check() {
        if grep -qF -- "$1" "$work/out"; then echo "ok    arm64 $image: $1"; else echo "FAIL  arm64 $image: $1"; status=1; fi
    }
    check 'Hello from BunnyHopper, in AArch64 EL1!'
    check 'on Raspberry Pi 4 (BCM2711, Cortex-A72)'
    check 'primes below 200000: 17984 ('
    check 'sha256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
    check 'bye'
    if [ "$(grep -c 'Hello from' "$work/out")" = 1 ]; then echo "ok    arm64 $image: one core runs, three park"
    else echo "FAIL  arm64 $image: one core runs, three park"; status=1; fi
    if [ "$code" = 33 ]; then echo "ok    arm64 $image: exit status 33"
    else echo "FAIL  arm64 $image: exit status $code, not 33"; status=1; fi
done
# The bring-up kernel (src/pi.bhop): the GIC and the timer's tick, in time.
timeout 30 "$qemu" -M raspi4b -kernel build/arm64/pi.elf -serial stdio -display none \
    -semihosting -no-reboot > "$work/raw" 2>&1
code=$?
tr -d '\r' < "$work/raw" > "$work/out"
check() {
    if grep -qF -- "$1" "$work/out"; then echo "ok    arm64 pi.elf: $1"; else echo "FAIL  arm64 pi.elf: $1"; status=1; fi
}
check "the OS kernel's AArch64 bring-up"
check 'gic: 224 interrupts'
ms=$(sed -n 's/^timer: 10 ticks at 100 Hz in \([0-9]*\) ms, counting at [0-9]* Hz$/\1/p' "$work/out")
if [ -n "$ms" ] && [ "$ms" -ge 95 ] && [ "$ms" -le 250 ]; then echo "ok    arm64 pi.elf: 10 timer ticks at 100 Hz, in $ms ms, and no other interrupts"
else echo "FAIL  arm64 pi.elf: 10 timer ticks at 100 Hz, in 95 to 250 ms, and no other interrupts: $(grep '^timer' "$work/out")"; status=1; fi
check 'MiB of it free'
check 'Hello from a static musl program on BunnyHopper 0.2 (aarch64)!'
check '  argv[1] = "on a Pi"'
check '  env: TERM=vt100'
check 'allocated 599500 bytes in 1000 blocks, and 8 MiB (2048 pages touched)'
check '[hello exited with status 3, '
if grep -q 'not yet\]' "$work/out"; then echo "FAIL  arm64 pi.elf: hello's system calls all known: $(grep 'not yet' "$work/out" | tr '\n' ' ')"; status=1
else echo "ok    arm64 pi.elf: hello's system calls all known"; fi
if [ "$code" = 33 ]; then echo "ok    arm64 pi.elf: exit status 33"
else echo "FAIL  arm64 pi.elf: exit status $code, not 33"; status=1; fi
# The OS kernel (src/os.bhop, KERNEL=os): typed into busybox's shell once its
# prompt is there, one line; then the USB keyboard and mouse, through QEMU's
# monitor (on a pipe), and a stick pulled out and a mouse plugged in; and
# at the end exit, the kernel monitor's disks (the SD card's and the
# DWC2's interrupts) and halt.
mkfifo "$work/in" "$work/mon.in" "$work/mon.out"
mkdir "$work/sd" "$work/stick"
echo "hello from the SD card" > "$work/sd/note.txt"
truncate -s 64M "$work/sd.img"                       # QEMU takes a power of two
printf 'start=2048, type=83\n' | sfdisk -q "$work/sd.img"
mkfs.ext2 -q -F -b 1024 -L card -E offset=1048576 -d "$work/sd" "$work/sd.img" 32M
echo "hello from a usb stick" > "$work/stick/stick.txt"
truncate -s 33M "$work/stick.img"
printf 'start=2048, type=83\n' | sfdisk -q "$work/stick.img"
mkfs.ext2 -q -F -b 4096 -L stick -E offset=1048576 -d "$work/stick" "$work/stick.img" 32M
timeout 240 "$qemu" -M raspi4b -m "$mem" -kernel build/arm64/os.elf -serial stdio -display none \
    -semihosting -no-reboot -drive if=sd,format=raw,file="$work/sd.img" \
    -device usb-kbd -device usb-mouse -drive if=none,id=stick,format=raw,file="$work/stick.img" \
    -device usb-storage,drive=stick,id=st -audiodev wav,id=a0,path="$work/tones.wav",out.frequency=48000 \
    -device usb-audio,audiodev=a0 -monitor pipe:"$work/mon" < "$work/in" > "$work/raw" 2>&1 &
qemu_pid=$!
cat "$work/mon.out" > "$work/mon.log" &
exec 3> "$work/in" 4> "$work/mon.in"
until_seen() {                                       # until $1 is in the output $2 times, or a minute
    waited=0
    until [ "$(grep -c -- "$1" "$work/raw")" -ge "$2" ] || [ $waited -ge 120 ]; do sleep 0.5; waited=$((waited + 1)); done
}
until_seen '~ #' 1
printf '%s\n' 'hello one two; fork; unix; inet; epollet; cputime; jit; pty; crash; echo abc | tr a-z A-Z; trap "echo got USR1" USR1; kill -USR1 $$; kms; ls -l /dev/mmcblk0p1; mount /dev/mmcblk0p1 /mnt && cat /mnt/note.txt && echo written on the Pi > /mnt/new.txt && umount /mnt; hello-glibc direct; resolve localhost; zsh -fc "zmodload zsh/datetime && echo zsh \$ZSH_VERSION, \${#\$(print -l /bin/*)} files in /bin"; if [ -x /bin/bsh ]; then bhello; bsh -c "echo bsh says hi" < /dev/null; capture uname -m; fi; mount /dev/sda1 /mnt && cat /mnt/stick.txt && cp /bin/busybox /mnt/bb && cmp /bin/busybox /mnt/bb && echo copied to the stick; umount /mnt; echo END-OF-CHECKS' >&3
until_seen END-OF-CHECKS 2
printf '%s\n' 'evtest /dev/input/event1 3 & sleep 1; echo MOUSE-READY' >&3
until_seen MOUSE-READY 2
printf 'mouse_move 10 20\nmouse_button 1\nmouse_button 0\n' >&4
sleep 3
for k in e c h o spc u s b k b spc shift-backslash spc t r spc a minus z spc shift-a minus shift-z ret; do
    printf 'sendkey %s\n' "$k" >&4
    sleep 0.2
done
until_seen USBKB 1
printf 'device_del st\n' >&4
until_seen 'sda1: gone' 1
printf 'device_add usb-mouse,id=m2\n' >&4
until_seen ', a mouse' 2
printf '%s\n' 'tone 440 1; tone 1000 0.5 44100 1; tone 440 1 48000 2 500; echo TONES-DONE' >&3
until_seen TONES-DONE 2
if [ -x build/arm64/root/usr/bin/pulseaudio ]; then     # and through PulseAudio (ARCH=arm64 user/pulse.sh)
    printf '%s\n' 'pulse > /tmp/pulse.log 2>&1 & n=0; until [ -S /run/user/0/pulse/native ] || [ $n -ge 200 ]; do sleep 0.1; n=$((n + 1)); done; tone -r 440 1 | XDG_RUNTIME_DIR=/run/user/0 /usr/bin/pacat --format=s16le --rate=48000 --channels=2; echo "pacat: $?"; kill %1; wait; echo PULSE-DONE' >&3
    until_seen PULSE-DONE 2
fi
printf 'exit\n' >&3
sleep 2
printf 'disks\n' >&3
sleep 1
printf 'halt\n' >&3
exec 3>&- 4>&-
wait $qemu_pid
code=$?
tr -d '\r' < "$work/raw" > "$work/out"
check() {
    if grep -qF -- "$1" "$work/out"; then echo "ok    arm64 os.elf: $1"; else echo "FAIL  arm64 os.elf: $1"; status=1; fi
}
check 'BunnyHopper OS: a kernel in BunnyHopper that runs Linux programs'
check 'interrupts: GIC-400, 224 lines; the timer on PPI 27, at 1000 Hz'
check 'net: the loopback only (no card)'
check 'BusyBox v1.36.1 (Ubuntu 1:1.36.1-6ubuntu3.1) built-in shell (ash)'
check 'Hello from a static musl program on BunnyHopper 0.2 (aarch64)!'
check 'allocated 599500 bytes in 1000 blocks, and 8 MiB (2048 pages touched)'
check 'exited with 7; counter 1, heap "parent'"'"'s"'
check 'unix: all ok'
check 'inet: all ok'
check 'epollet: eventfd 1 1 0 pipe 1 1 0 socket 1 1 0'
check 'cputime: all ok'
check 'jit: 42 7'
check 'pty: all ok'
check 'crash: segmentation fault at 0x0 (pc '
check 'ABC'
check 'got USR1'
check 'kernel monitor: type help'
check 'kms: ok version: simpledrm'
check 'kms: ok page flips at 60 a second, each with its event'
check 'kms: all ok'
check 'sd: mmcblk0, 64 MiB, by DMA, on its interrupt (SPI 126)'
sd_irqs=$(sed -n 's/^interrupts: .*, sd \([0-9]*\),.*$/\1/p' "$work/out")
if [ "${sd_irqs:-0}" -gt 0 ]; then echo "ok    arm64 os.elf: the SD card's interrupts came ($sd_irqs)"
else echo "FAIL  arm64 os.elf: the SD card's interrupts came: $(grep '^interrupts: usb' "$work/out")"; status=1; fi
usb_irqs=$(sed -n 's/^interrupts: .*, usb transfers \([0-9]*\)$/\1/p' "$work/out")
if [ "${usb_irqs:-0}" -gt 0 ]; then echo "ok    arm64 os.elf: USB transfers slept on the DWC2's interrupt ($usb_irqs)"
else echo "FAIL  arm64 os.elf: USB transfers slept on the DWC2's interrupt: $(grep '^interrupts: usb' "$work/out")"; status=1; fi
check 'mmcblk0p1: 63 MiB'
check '179,   1'
check 'hello from the SD card'
check 'Hello from a dynamically linked glibc program on BunnyHopper 0.2 (aarch64)!'
check '  argv[1] = "direct"'
check 'resolve: localhost 127.0.0.1'
check 'ifaddr: lo 127.0.0.1'
check 'zsh 5.9, '
if [ -x build/arm64/root/bin/bsh ]; then
    check 'Hello from a BunnyHopper program! 1 + ... + 1000 = 500500'
    check 'bsh says hi'
    check 'out 1: aarch64'
    check 'captured 8 bytes of output and 0 of errors; exit status 0'
fi
check 'usb: port 1, 0409:55aa, a hub'
check 'usb: port 1.1, 0627:0001, a keyboard'
check 'usb: port 1.2, 0627:0001, a mouse'
check 'usb: port 1.3, 46f4:0001, storage'
check 'sda: QEMU     QEMU HARDDISK, 33 MiB'
check 'hello from a usb stick'
check 'copied to the stick'
check 'evtest: type 2 code 0 value 10'
check 'evtest: type 2 code 1 value 20'
check 'evtest: type 1 code 272 value 1'
check 'evtest: type 1 code 272 value 0'
check 'USBKB'
check 'usb: port 1.3 unplugged'
if [ "$(grep -c ', a mouse' "$work/out")" -ge 2 ]; then echo "ok    arm64 os.elf: a mouse plugged in"
else echo "FAIL  arm64 os.elf: a mouse plugged in"; status=1; fi
check 'usb: port 1.4, 46f4:0002, a speaker'
check 'sound: a USB speaker, 48 kHz'
check 'tone: 440 Hz, 1 s, at 48000 Hz, 2 channels; room 16 of 16 fragments of 4096 bytes'
check 'tone: 1000 Hz, 0.5 s, at 48000 Hz, 1 channels'
# What the speaker played (QEMU's WAV file, its sizes set if it left them
# 0): split where it is quiet for 10 ms, a line a sound, its length, its
# pitch (from zero crossings), and whether its largest step between
# samples is no more than a clean sine's (+15%): no clicks.
python3 -I - "$work/tones.wav" > "$work/sounds" <<'PY'
import io, math, struct, sys, wave
d = bytearray(open(sys.argv[1], "rb").read())
d[4:8] = struct.pack("<I", len(d) - 8)
d[40:44] = struct.pack("<I", len(d) - 44)
w = wave.open(io.BytesIO(bytes(d)))
rate, ch, n = w.getframerate(), w.getnchannels(), w.getnframes()
left = struct.unpack(f"<{n * ch}h", w.readframes(n))[0::ch]
sounds, start, quiet = [], None, 0
for i, v in enumerate(left):
    if abs(v) > 200:
        if start is None: start = i
        quiet = 0
    elif start is not None:
        quiet += 1
        if quiet > rate // 100:
            sounds.append((start, i - quiet)); start = None
if start is not None: sounds.append((start, n - 1 - quiet))
for a, b in sounds:
    seg = left[a:b + 1]
    if len(seg) < 2:
        print("click"); continue
    hz = sum(1 for i in range(1, len(seg)) if seg[i - 1] < 0 <= seg[i]) * rate / len(seg)
    peak = max(abs(v) for v in seg)
    step = max(abs(seg[i] - seg[i - 1]) for i in range(1, len(seg)))
    clean = step <= 1.15 * 2 * math.pi * hz * peak / rate + 50
    print(f"{len(seg) / rate:.2f} s, {round(hz / 10) * 10} Hz, {'clean' if clean else 'clicks'}")
PY
expect='1.00 s, 440 Hz, clean
0.50 s, 1000 Hz, clean
0.25 s, 440 Hz, clean
0.25 s, 440 Hz, clean
0.25 s, 440 Hz, clean
0.25 s, 440 Hz, clean'
if [ -x build/arm64/root/usr/bin/pulseaudio ]; then
    check 'pacat: 0'
    expect="$expect
1.00 s, 440 Hz, clean"
fi
if [ "$(cat "$work/sounds")" = "$expect" ]; then
    echo "ok    arm64 os.elf: the speaker played them all, in one piece each, at their pitch, without clicks"
else
    echo "FAIL  arm64 os.elf: the speaker played them all, in one piece each, at their pitch, without clicks"
    status=1
    cat "$work/sounds"
fi
dd if="$work/stick.img" of="$work/stick-part.img" bs=1M skip=1 status=none
if e2fsck -fn "$work/stick-part.img" > "$work/fsck" 2>&1 && debugfs -R 'dump bb '"$work/bb" "$work/stick-part.img" 2>/dev/null && cmp -s "$work/bb" build/arm64/root/bin/busybox
then echo "ok    arm64 os.elf: the stick's ext2 clean after, with busybox on it"
else echo "FAIL  arm64 os.elf: the stick's ext2 clean after, with busybox on it"; status=1; fi
dd if="$work/sd.img" of="$work/part.img" bs=1M skip=1 status=none
if e2fsck -fn "$work/part.img" > "$work/fsck" 2>&1; then echo "ok    arm64 os.elf: the SD card's ext2 clean after"
else echo "FAIL  arm64 os.elf: the SD card's ext2 clean after: $(tail -3 "$work/fsck" | tr '\n' ' ')"; status=1; fi
if [ "$(debugfs -R 'cat new.txt' "$work/part.img" 2>/dev/null)" = "written on the Pi" ]; then echo "ok    arm64 os.elf: a file written to the SD card"
else echo "FAIL  arm64 os.elf: a file written to the SD card"; status=1; fi
if grep -q 'system call .* is not implemented' "$work/out"; then echo "FAIL  arm64 os.elf: every system call known: $(grep 'is not implemented' "$work/out" | tr '\n' ' ')"; status=1
else echo "ok    arm64 os.elf: every system call known"; fi
if [ "$code" = 33 ]; then echo "ok    arm64 os.elf: exit status 33"
else echo "FAIL  arm64 os.elf: exit status $code, not 33"; status=1; fi
# The network, on a USB Ethernet adapter (QEMU's usb-net, CDC ECM) on the
# user network: DHCP; busybox wget fetches a page and 2 MiB from an HTTP
# server on the host; inet fetches the page; glibc's getifaddrs and
# getaddrinfo; and busybox httpd in the guest, through a forwarded port,
# serves a page and 1 MiB to curl on the host.
mkdir "$work/www"
printf '<p>from the host</p>\n' > "$work/www/index.html"
head -c 2097152 /dev/urandom > "$work/www/big.bin"
big=$(sha256sum < "$work/www/big.bin" | cut -c1-64)
free_port() { python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }
port=$(free_port)
fwd=$(free_port)
python3 -I -m http.server --bind 127.0.0.1 "$port" --directory "$work/www" > "$work/server.log" 2>&1 &
server=$!
mkfifo "$work/net-in"
timeout 200 "$qemu" -M raspi4b -m "$mem" -kernel build/arm64/os.elf -serial stdio -display none \
    -semihosting -no-reboot -netdev user,id=n0,hostfwd=tcp:127.0.0.1:$fwd-:8000 -device usb-net,netdev=n0 \
    < "$work/net-in" > "$work/raw" 2>&1 &
qemu_pid=$!
exec 3> "$work/net-in"
until_seen '~ #' 1
until_seen 'net: 10.0.2.15' 1
printf '%s\n' "wget -q -O - http://10.0.2.2:$port/; wget -q -O /tmp/big.bin http://10.0.2.2:$port/big.bin; sha256sum /tmp/big.bin; inet 10.0.2.2:$port; resolve localhost; mkdir -p /www; echo '<p>from the guest</p>' > /www/index.html; dd if=/dev/urandom of=/www/r.bin bs=1024 count=1024 2>/dev/null; sha256sum /www/r.bin; httpd -p 8000 -h /www; echo NET-READY" >&3
until_seen NET-READY 2
printf 'guest page: %s\n' "$(curl -s -m 20 "http://127.0.0.1:$fwd/")" > "$work/host"
printf 'guest file: %s\n' "$(curl -s -m 60 "http://127.0.0.1:$fwd/r.bin" | sha256sum | cut -c1-64)" >> "$work/host"
printf 'halt\n' >&3
exec 3>&-
wait $qemu_pid
kill "$server"
tr -d '\r' < "$work/raw" > "$work/out"
check() {
    if grep -qF -- "$1" "$work/out" "$work/host"; then echo "ok    arm64 net: $1"; else echo "FAIL  arm64 net: $1"; status=1; fi
}
check 'usb: port 1.1, 0525:a4a2, Ethernet'
check 'net: USB Ethernet 52:54:00:12:34:57, polled'
check 'net: 10.0.2.15/24 via 10.0.2.2, DNS 10.0.2.3'
check '<p>from the host</p>'
check "$big  /tmp/big.bin"
if grep -qE 'inet: fetch: [1-9][0-9]+ bytes, sum [0-9a-f]{8}$' "$work/out"; then echo "ok    arm64 net: inet fetches it"
else echo "FAIL  arm64 net: inet fetches it"; status=1; fi
check 'ifaddr: eth0 10.0.2.15'
check 'resolve: localhost 127.0.0.1'
check 'guest page: <p>from the guest</p>'
guest=$(grep -oE '^[0-9a-f]{64}  /www/r.bin' "$work/out" | cut -c1-64)
if [ -n "$guest" ] && grep -qF "guest file: $guest" "$work/host"; then echo "ok    arm64 net: 1 MiB from the guest to the host"
else echo "FAIL  arm64 net: 1 MiB from the guest to the host"; status=1; fi
exit $status
