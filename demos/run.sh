#!/bin/sh
# Boots build/$KERNEL.bin (default kernel) in QEMU. Serial output goes to stdout; the kernel
# exits through isa-debug-exit, so status 33 means success.
cd "$(dirname "$0")/.."
exec timeout 30 qemu-system-x86_64 -accel kvm -accel tcg -cpu max -kernel "build/${KERNEL:-kernel}.bin" -serial stdio -display none \
    -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
