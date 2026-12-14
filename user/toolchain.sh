#!/bin/sh
# The BunnyHopper compiler, to run on the OS: ../build/toolchain.img, an
# ext2 disk to mount at /opt/toolchain, with
# - bin/bhopc: $BHOPC, stripped. It carries its standard library and
#   runtime in itself and unpacks them into $XDG_CACHE_HOME (or
#   ~/.cache) the first time;
# - what bhopc links with, `cc` (this machine's gcc driver), and what gcc
#   runs and reads for that: collect2 and its LTO plugin, ld (binutils', with its libraries
#   in lib/ and found through its RPATH), the C runtime's start files,
#   libgcc, and glibc's files for linking (libc_nonshared.a, and libc.so
#   and libm.so, linker scripts that name where the libraries are on the
#   OS). The tree is laid out as gcc's is under /usr here, so that gcc,
#   which finds its parts relative to itself, finds them on the disk. No
#   cc1 or as: bhopc writes object files itself, and gcc only links;
# - src/: this project's BunnyHopper sources (git's copy), and hello.bhop.
# The programs bhopc builds link to the boot tree's glibc (build.sh copies
# it from this machine, like these).
#
# On the OS (DISK2=build/toolchain.img ./os-run.sh, INIT=/bin/zsh):
#   mount -t ext2 -o ro /dev/hdb /opt/toolchain
#   cd /tmp && bhopc build /opt/toolchain/hello.bhop -o hello && ./hello
#   cd /opt/toolchain/src && bhopc build -o /tmp/wlbunny wlbunny.bhop
# /etc/zsh/zshrc puts /opt/toolchain/bin on PATH, and /bin/desktop mounts
# hdb there when it holds the toolchain (os-desktop.sh gives it as DISK2).
set -eu
cd "$(dirname "$0")"
: "${BHOPC:?BHOPC must name the bhopc to put on the disk}"
tree=../build/toolchain-tree
img=../build/toolchain.img
triple=$(cc -dumpmachine)
ver=$(cc -dumpversion)
rm -rf "$tree"
mkdir -p "$tree/bin" "$tree/lib/$triple" "$tree/lib/gcc/$triple/$ver" "$tree/libexec/gcc/$triple/$ver"

strip -o "$tree/bin/bhopc" "$BHOPC"
cp "$(readlink -f "$(command -v cc)")" "$tree/bin/cc"
cp "$(cc -print-prog-name=collect2)" "$tree/libexec/gcc/$triple/$ver/collect2"
# Ubuntu's gcc always has ld load the LTO plugin (-fuse-linker-plugin);
# it reads LTO objects only, which bhopc does not write.
cp "$(cc -print-prog-name=liblto_plugin.so)" "$tree/libexec/gcc/$triple/$ver/"
cp "$(readlink -f "$(command -v ld.bfd)")" "$tree/bin/ld"
# ld's libraries, beside the tree's other ones, found by its RPATH (an
# RPATH, not a RUNPATH, so that it serves libbfd's own libraries too).
ldd "$tree/bin/ld" | awk '/=> \// { print $3 }' | while read -r path; do
    case "$(basename "$path")" in libc.so.6|libm.so.6) continue ;; esac
    cp -L "$path" "$tree/lib/"
done
patchelf --force-rpath --set-rpath '$ORIGIN/../lib' "$tree/bin/ld"

# gcc's own files: the start and end files around a program, and libgcc.
gccdir=$(dirname "$(cc -print-libgcc-file-name)")
for f in crtbegin.o crtbeginS.o crtend.o crtendS.o libgcc.a libgcc_eh.a libgcc_s.so; do
    cp "$gccdir/$f" "$tree/lib/gcc/$triple/$ver/"
done
# glibc's: the start files, and the libraries to link against. libatomic
# and libgcc_s are copied whole (bhopc's programs link -latomic); libc and
# libm are linker scripts naming the boot tree's copies.
libdir=/usr/lib/$triple
for f in crt1.o Scrt1.o crti.o crtn.o libc_nonshared.a; do
    cp "$libdir/$f" "$tree/lib/$triple/"
done
cp -L "$libdir/libatomic.so.1" "$libdir/libgcc_s.so.1" "$libdir/libmvec.so.1" "$tree/lib/$triple/"
ln -s libatomic.so.1 "$tree/lib/$triple/libatomic.so"
cp -L "$libdir/libpthread.a" "$libdir/libdl.a" "$libdir/librt.a" "$tree/lib/$triple/"
cat > "$tree/lib/$triple/libc.so" <<EOF
/* glibc: the boot tree's shared library, and what only its static one has */
OUTPUT_FORMAT(elf64-x86-64)
GROUP ( /lib/$triple/libc.so.6 /opt/toolchain/lib/$triple/libc_nonshared.a  AS_NEEDED ( /lib64/ld-linux-x86-64.so.2 ) )
EOF
cat > "$tree/lib/$triple/libm.so" <<EOF
OUTPUT_FORMAT(elf64-x86-64)
GROUP ( /lib/$triple/libm.so.6  AS_NEEDED ( /opt/toolchain/lib/$triple/libmvec.so.1 ) )
EOF

# This project's BunnyHopper sources, as they are in git, to build on the
# OS: the kernel (os.bhop and its modules), the shell, the demos.
mkdir -p "$tree/src"
git -C .. ls-files -z --cached --others --exclude-standard '*.bhop' 'pkg/*' | (cd .. && xargs -0 cp --parents -t "user/$tree/src")
# A first program, to try.
cat > "$tree/hello.bhop" <<'EOF'
import "std/io";

pub fn main() {
    io.print("hello from BunnyHopper, built on BunnyHopper OS\n");
}
EOF

size=$(du -sm "$tree" | cut -f1)
rm -f "$img"
mkfs.ext2 -q -F -b 4096 -L toolchain -d "$tree" "$img" "$((size + size / 4 + 16))M"
echo "built $img ($(du -sh "$img" | cut -f1))"
