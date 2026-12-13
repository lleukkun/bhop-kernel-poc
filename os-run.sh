#!/bin/sh
# Boots the OS kernel (build/os.bin) with the file tree in build/root
# (user/build.sh) as modules, each with its path in the tree after its name,
# and the console on stdio. KEYMAP=fi picks the PS/2 keyboard's keymap (us
# by default); INIT=/bin/zsh starts zsh instead of /bin/sh (bsh); DISK=FILE
# is the first IDE disk (hda), DISK2, DISK3 and DISK4 the others (hdb,
# hdc, hdd); a FILE can be any QEMU drive, blkdebug:CONFIG:IMAGE say. Extra
# arguments go to QEMU: -display gtk shows the screen, to type on.
cd "$(dirname "$0")"
# A symbolic link in the tree (to a file in its directory) is one more
# path of its target's module.
mods=$(cd build/root && { find . -type l -printf 'L %h/%l %p\n'; find . -type f -printf 'F %p\n' | sort; } |
    awk '$1 == "L" { links[$2] = links[$2] " " substr($3, 2); next }
         { p = substr($2, 2); m = m (m == "" ? "" : ",") "build/root" p " " p links[$2] }
         END { print m }')
set -- -append "keymap=${KEYMAP:-us}${INIT:+ init=$INIT}" \
    ${DISK:+-drive "file=$DISK,format=raw,if=ide,index=0"} ${DISK2:+-drive "file=$DISK2,format=raw,if=ide,index=1"} \
    ${DISK3:+-drive "file=$DISK3,format=raw,if=ide,index=2"} ${DISK4:+-drive "file=$DISK4,format=raw,if=ide,index=3"} "$@"
exec qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m 512 -kernel build/os.bin -initrd "$mods" \
    -serial stdio -display none -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
