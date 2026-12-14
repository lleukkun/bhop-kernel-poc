#!/bin/sh
# Boots build/$KERNEL.bin (default kernel) in QEMU. Serial output goes to stdout; the kernel
# exits through isa-debug-exit, so status 33 means success.
# ARCH=arm64 boots build/arm64/$KERNEL.elf on a Raspberry Pi 4B instead (QEMU from
# tools/build-qemu.sh, or QEMU_AARCH64); it exits through semihosting, with 33 too.
# Stopped after 30 s, but KERNEL=os, whose shell is there until halt. MEM: the
# Pi's RAM, 1G, 2G (QEMU's own), 4G or 8G (tools/build-qemu.sh's QEMU only).
cd "$(dirname "$0")/.."
if [ "${ARCH:-x86}" = arm64 ]; then
    limit=30
    [ "${KERNEL:-kernel}" = os ] && limit=0                 # 0: no limit
    exec timeout $limit "${QEMU_AARCH64:-build/qemu/bin/qemu-system-aarch64}" -M raspi4b \
        ${MEM:+-m "$MEM"} -kernel "build/arm64/${KERNEL:-kernel}.elf" -serial stdio -display none -semihosting -no-reboot "$@"
fi
exec timeout 30 qemu-system-x86_64 -accel kvm -accel tcg -cpu max -kernel "build/${KERNEL:-kernel}.bin" -serial stdio -display none \
    -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
