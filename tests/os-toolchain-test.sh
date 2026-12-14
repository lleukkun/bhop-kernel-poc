#!/bin/sh
# Boots the OS kernel into zsh with the toolchain's disk
# (build/toolchain.img, user/toolchain.sh) as hda and a blank ext2 disk as
# hdb, and builds BunnyHopper programs on it with bhopc: hello.bhop (bhopc
# unpacks its library into ~/.cache, compiles, and links with gcc and ld
# from the disk), the shell (user/bsh.bhop), which then runs a command,
# and the kernel's own object (os.bhop), written to hdb. On the host, the
# kernel's object has the same code (.text) as one built here, and the
# same data but for the standard library's source paths. Needs
# build/os.bin, build/root (user/build.sh) and build/toolchain.img, and
# BHOPC (or bhopc on PATH) for the build on the host.
set -u
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkfs.ext2 -q -b 1024 -L out "$work/out.img" 32M
{
sleep 4
for line in \
    'mkdir -p /opt/toolchain /tmp/out && mount -t ext2 -o ro /dev/hda /opt/toolchain && mount -t ext2 /dev/hdb /tmp/out && echo mounted both' \
    'cd /tmp && bhopc build /opt/toolchain/hello.bhop -o hello && ./hello' \
    'ls -d ~/.cache/bhopc/bundle-* | wc -l' \
    'cd /opt/toolchain/src/user && bhopc build --opt=3 -o /tmp/bsh bsh.bhop && /tmp/bsh -c "echo bsh built here says hi" < /dev/null' \
    'cd /opt/toolchain/src && bhopc build --opt=3 --emit-obj /tmp/out/os.o os.bhop; echo "kernel: $?"' \
    'cd /; umount /tmp/out; echo unmounted' \
    'exit'
do
    printf '%s\r' "$line"
    sleep 4
done
} | DISK=build/toolchain.img DISK2="$work/out.img" MEM=3G INIT=/bin/zsh NIC=none timeout 60 ./os-run.sh 2>&1 |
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
# The kernel's object, built here from the same sources.
debugfs -R "dump /os.o $work/os-os.o" "$work/out.img" 2>/dev/null
(cd build/toolchain-tree/src && "${BHOPC:-bhopc}" build --opt=3 --emit-obj "$work/os-host.o" os.bhop)
section() { objcopy --dump-section "$2=$work/sec" "$1" /dev/null 2>/dev/null && sha256sum < "$work/sec"; }
paths() { objcopy --dump-section ".rodata=$work/sec" "$1" /dev/null && strings -n 8 "$work/sec" | grep -v '/std/.*\.bhop$'; }
if [ -s "$work/os-os.o" ] && [ "$(section "$work/os-os.o" .text)" = "$(section "$work/os-host.o" .text)" ]; then
    echo "ok    toolchain: the kernel's code is the host's"
else
    echo "FAIL  toolchain: the kernel's code is the host's"; status=1
fi
if [ -s "$work/os-os.o" ] && [ "$(paths "$work/os-os.o" | md5sum)" = "$(paths "$work/os-host.o" | md5sum)" ]; then
    echo "ok    toolchain: and its data, but for the library's paths"
else
    echo "FAIL  toolchain: and its data, but for the library's paths"; status=1
fi
if [ $status -ne 0 ]; then tail -30 "$work/out"; fi
exit $status
