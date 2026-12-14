#!/bin/sh
# Boots the OS kernel into zsh with the toolchain's disk
# (build/toolchain.img, user/toolchain.sh) as hda and a blank ext2 disk as
# hdb, and builds on it with bhopc: hello.bhop (bhopc unpacks its library
# into ~/.cache, compiles, and links with gcc and ld from the disk), the
# shell (user/bsh.bhop), which then runs a command, and the OS kernel
# itself, with build.sh (bhopc, cc1, as, ld, objcopy, and png2bgra built
# on the way), its os.bin written to hdb. The same build on the host, from
# the same sources in the same place, makes the same os.bin, byte for
# byte; and the kernel built on the OS boots. Needs build/os.bin,
# build/root (user/build.sh) and build/toolchain.img (with its tree,
# build/toolchain-tree, whose bhopc builds on the host too).
set -u
cd "$(dirname "$0")/.."
top=$(pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkfs.ext2 -q -b 1024 -L out "$work/out.img" 32M
# Typed in, then a pause: SECONDS, if given, else 4.
type_in() { printf '%s\r' "$1"; sleep "${2:-4}"; }
# The kernel's build, here and on the OS: in $work/src, with bhopc's library
# unpacked into $work/cache, so that the paths it records are the same. By
# ash: /bin/sh on the OS is bsh, which isn't a POSIX shell.
build="cd $work/src && XDG_CACHE_HOME=$work/cache BHOPC=bhopc KERNEL=os ash ./build.sh"
{
sleep 4
type_in 'mkdir -p /opt/toolchain /tmp/out && mount -t ext2 -o ro /dev/hda /opt/toolchain && mount -t ext2 /dev/hdb /tmp/out && echo mounted both'
type_in 'cd /tmp && bhopc build /opt/toolchain/hello.bhop -o hello && ./hello'
type_in 'ls -d ~/.cache/bhopc/bundle-* | wc -l'
type_in 'cd /opt/toolchain/bunnyhopper/user && bhopc build --opt=3 -o /tmp/bsh bsh.bhop && /tmp/bsh -c "echo bsh built here says hi" < /dev/null'
type_in "mkdir -p $work && cp -r /opt/toolchain/bunnyhopper $work/src && $build > /tmp/build.log 2>&1 && cp build/os.bin /tmp/out/; echo \"kernel: \$?\"" 15
type_in 'cd /; umount /tmp/out; echo unmounted'
type_in 'exit'
} | DISK=build/toolchain.img DISK2="$work/out.img" MEM=3G INIT=/bin/zsh NIC=none timeout 90 ./os-run.sh 2>&1 |
    tr -d '\r' | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' > "$work/out"
status=0
check() {
    if grep -qxF -- "$1" "$work/out"; then echo "ok    toolchain: $1"; else echo "FAIL  toolchain: $1"; status=1; fi
}
check 'mounted both'
check 'hello from BunnyHopper, built on BunnyHopper OS'
check '1'
check 'bsh built here says hi'
check 'kernel: 0'
check 'unmounted'
# The kernel built on the OS, and the same build here.
debugfs -R "dump /os.bin $work/os-os.bin" "$work/out.img" 2>/dev/null
cp -r build/toolchain-tree/bunnyhopper "$work/src"
# The disk's bhopc here too (a bhopc in its source tree reads the library
# from there, not from what it carries, and records those paths).
(cd "$work/src" && XDG_CACHE_HOME="$work/cache" BHOPC="$top/build/toolchain-tree/bin/bhopc" KERNEL=os ./build.sh) > "$work/host-build.log" 2>&1
if [ -s "$work/os-os.bin" ] && cmp -s "$work/os-os.bin" "$work/src/build/os.bin"; then
    echo "ok    toolchain: the kernel built on the OS is the host's, byte for byte"
else
    echo "FAIL  toolchain: the kernel built on the OS is the host's, byte for byte"; status=1
fi
# And it boots.
{
sleep 4
type_in 'echo "up on $(uname -r), built on the OS"'
type_in 'exit'
} | OSBIN="$work/os-os.bin" INIT=/bin/zsh NIC=none timeout 30 ./os-run.sh 2>&1 | tr -d '\r' > "$work/boot"
if grep -q '^up on .*, built on the OS$' "$work/boot"; then
    echo "ok    toolchain: and boots"
else
    echo "FAIL  toolchain: and boots"; status=1; tail -10 "$work/boot"
fi
if [ $status -ne 0 ]; then tail -30 "$work/out"; fi
exit $status
