#!/bin/sh
# Boots the OS kernel (build/os.bin) with the file tree in build/root
# (user/build.sh) as modules, each with its path in the tree after its name,
# and the console on stdio. KEYMAP=fi picks the PS/2 keyboard's keymap (us
# by default); INIT=/bin/zsh starts zsh instead of /bin/sh (bsh). Extra
# arguments go to QEMU: -display gtk shows the screen, to type on.
cd "$(dirname "$0")"
# A symbolic link in the tree (to a file in its directory) is one more
# path of its target's module.
mods=$(cd build/root && { find . -type l -printf 'L %h/%l %p\n'; find . -type f -printf 'F %p\n' | sort; } |
    awk '$1 == "L" { links[$2] = links[$2] " " substr($3, 2); next }
         { p = substr($2, 2); m = m (m == "" ? "" : ",") "build/root" p " " p links[$2] }
         END { print m }')
set -- -append "keymap=${KEYMAP:-us}${INIT:+ init=$INIT}" "$@"
exec qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m 512 -kernel build/os.bin -initrd "$mods" \
    -serial stdio -display none -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
