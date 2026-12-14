#!/bin/sh
# Builds build/qemu/bin/qemu-system-aarch64 from QEMU 11.1.3, for the
# raspi4b machine (QEMU 9.0 and later; distributions often ship older).
# The tarball is pinned by its SHA-256; it was checked against its
# signature by the QEMU release key, CEACC9E15534EBABB82D3FA03353C9CEF108B584.
set -eu
cd "$(dirname "$0")/.."
version=11.1.3
sha256=5a8289c7940dc77d3873c81a6c29ba3afe1446fc9d36e77fa1658cdbecb84b22
dir=build/qemu
mkdir -p "$dir"
cd "$dir"
[ -f "qemu-$version.tar.xz" ] || curl -sSfLO "https://download.qemu.org/qemu-$version.tar.xz"
echo "$sha256  qemu-$version.tar.xz" | sha256sum -c --quiet
[ -d "qemu-$version" ] || tar xJf "qemu-$version.tar.xz"
cd "qemu-$version"
./configure --prefix="$(cd .. && pwd)" --target-list=aarch64-softmmu \
    --enable-gtk --enable-sdl --enable-slirp --disable-docs --disable-werror >/dev/null
make -j"$(nproc)" >/dev/null
make install >/dev/null
echo "built $dir/bin/qemu-system-aarch64"
