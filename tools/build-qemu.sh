#!/bin/sh
# Builds build/qemu/bin/qemu-system-aarch64 from QEMU 11.1.3, for the
# raspi4b machine (QEMU 9.0 and later; distributions often ship older).
# The tarball is pinned by its SHA-256; it was checked against its
# signature by the QEMU release key, CEACC9E15534EBABB82D3FA03353C9CEF108B584.
# Patched (tools/qemu-raspi4b-ram.patch) so that raspi4b takes -m 1G, 2G,
# 4G or 8G, as Pi 4 boards come, where QEMU has only 2 GiB; and
# (tools/qemu-raspi4b-emmc2.patch) so that the SD card is on the EMMC2,
# with its DMA, as on a Pi 4, where QEMU has it on the older EMMC, which
# has none.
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
grep -q 'A Pi 4 with the RAM -m asks for' hw/arm/raspi.c || patch -s -p1 < ../../../tools/qemu-raspi4b-ram.patch
grep -q 'BCM2838_EMMC2_CAPAREG' hw/arm/bcm2838_peripherals.c || patch -s -p1 < ../../../tools/qemu-raspi4b-emmc2.patch
./configure --prefix="$(cd .. && pwd)" --target-list=aarch64-softmmu \
    --enable-gtk --enable-sdl --enable-slirp --disable-docs --disable-werror >/dev/null
make -j"$(nproc)" >/dev/null
make install >/dev/null
echo "built $dir/bin/qemu-system-aarch64"
