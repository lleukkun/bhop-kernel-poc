#!/bin/sh
# Boots the first kernel built for AArch64 (ARCH=arm64 ./build.sh) on QEMU's
# Raspberry Pi 4B, as its ELF and as kernel8.img, the flat image a Pi's
# firmware loads, and checks what it says on the serial line and that it
# ends through semihosting with status 33. Only one greeting: the other three
# cores park. Then the OS kernel's bring-up (src/pi.bhop, KERNEL=pi): the
# GIC and the generic timer's tick, RAM from the firmware, and
# user/hello.c for AArch64 musl at EL0: its arguments, environment, brk
# and mmap (pages made when first touched) and exit status. Needs qemu-system-aarch64 9.0 or later (raspi4b):
# tools/build-qemu.sh builds one into build/qemu, or set QEMU_AARCH64.
set -u
cd "$(dirname "$0")/.."
qemu=${QEMU_AARCH64:-build/qemu/bin/qemu-system-aarch64}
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
exit $status
