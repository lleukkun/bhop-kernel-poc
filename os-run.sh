#!/bin/sh
# Boots the OS kernel (build/os.bin) with the file tree in build/root
# (user/build.sh) as modules, each with its path in the tree after its name,
# and the console on stdio. Extra arguments go to QEMU.
cd "$(dirname "$0")"
mods=$(cd build/root && find . -type f | sort | sed 's|^\.\(.*\)|build/root\1 \1|' | paste -sd, -)
exec qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m 512 -kernel build/os.bin -initrd "$mods" \
    -serial stdio -display none -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
