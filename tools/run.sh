#!/bin/sh
# Boots build/$KERNEL.bin (default kernel) in QEMU. Serial output goes to stdout; the kernel
# exits through isa-debug-exit, so status 33 means success.
# ARCH=arm64 boots build/arm64/$KERNEL.elf on a Raspberry Pi 4B instead (QEMU from
# tools/build-qemu.sh, or QEMU_AARCH64); it exits through semihosting, with 33 too.
cd "$(dirname "$0")/.."
if [ "${ARCH:-x86}" = arm64 ]; then
    exec timeout 30 "${QEMU_AARCH64:-build/qemu/bin/qemu-system-aarch64}" -M raspi4b \
        -kernel "build/arm64/${KERNEL:-kernel}.elf" -serial stdio -display none -semihosting -no-reboot "$@"
fi
exec timeout 30 qemu-system-x86_64 -accel kvm -accel tcg -cpu max -kernel "build/${KERNEL:-kernel}.bin" -serial stdio -display none \
    -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
