#!/bin/sh
# Boots the OS kernel (build/os.bin) with the user programs in build/user as
# modules, the console on stdio. Extra arguments go to QEMU.
cd "$(dirname "$0")"
mods=$(ls build/user/* | tr '\n' ',' | sed 's/,$//')
exec qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m 512 -kernel build/os.bin -initrd "$mods" \
    -serial stdio -display none -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
