#!/bin/sh
# Boots the OS kernel (build/os.bin) with the file tree in build/root
# (user/build.sh) as modules, each with its path in the tree after its name,
# and the console on stdio. KEYMAP=fi picks the PS/2 keyboard's keymap (us
# by default). Extra arguments go to QEMU: -display gtk shows the screen,
# to type on.
cd "$(dirname "$0")"
mods=$(cd build/root && find . -type f | sort | sed 's|^\.\(.*\)|build/root\1 \1|' | paste -sd, -)
set -- -append "keymap=${KEYMAP:-us}" "$@"
exec qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m 512 -kernel build/os.bin -initrd "$mods" \
    -serial stdio -display none -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
