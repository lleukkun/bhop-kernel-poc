#!/bin/sh
# USB: boots the OS kernel into zsh with a USB stick (QEMU's usb-storage on
# an xHCI controller) holding an ext2 file system in an MBR partition, and
# over the serial port reads it, copies megabytes to it and back, and
# unmounts it; then e2fsck must find it clean and debugfs what was
# written. The keyboard is os-keys-test.py's. Needs build/os.bin and
# build/root with zsh and busybox (user/build.sh), mkfs.ext2, e2fsck,
# debugfs and sfdisk.
set -u
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tree"
printf 'hello from a usb stick\n' > "$work/tree/stick.txt"
seq 1 300000 > "$work/tree/seq.txt"
truncate -s 33M "$work/stick.img"
printf 'start=2048, type=83\n' | sfdisk -q "$work/stick.img"
mkfs.ext2 -q -F -b 4096 -L stick -E offset=1048576 -d "$work/tree" "$work/stick.img" 32M
out=$work/out
{
sleep 5
for line in \
    'mount -t ext2 /dev/sda1 /mnt && cat /mnt/stick.txt' \
    'md5sum /mnt/seq.txt | cut -c1-32' \
    'cp /bin/busybox /mnt/bb && cmp /bin/busybox /mnt/bb && echo copied' \
    'seq 1 900000 > /mnt/big.txt; wc -l < /mnt/big.txt' \
    'umount /mnt; echo unmounted $?' \
    'mount -t ext2 /dev/sda1 /mnt && md5sum /mnt/big.txt | cut -c1-32; umount /mnt' \
    'exit'
do
    printf '%s\r' "$line"
    sleep 3
done
printf '%s\n' 'halt'
sleep 2
} |
    USBDISK=$work/stick.img INIT=/bin/zsh timeout 90 ./os-run.sh 2>&1 |
    sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r\017' > "$out"
status=0
check() {
    if grep -aqF -- "$1" "$out"; then printf 'ok    usb: %s\n' "$1"; else printf 'FAIL  usb: %s\n' "$1"; status=1; fi
}
check ', storage'
check 'sda: QEMU     QEMU HARDDISK, 33 MiB'
check 'sda1: 32 MiB'
check 'hello from a usb stick'
check "$(seq 1 300000 | md5sum | cut -c1-32)"
check 'copied'
check '900000'
check 'unmounted 0'
check "$(seq 1 900000 | md5sum | cut -c1-32)"
check 'bye'
dd if="$work/stick.img" of="$work/part.img" bs=1M skip=1 2>/dev/null
if e2fsck -fn "$work/part.img" > "$work/fsck" 2>&1; then echo 'ok    host: e2fsck'; else echo 'FAIL  host: e2fsck'; cat "$work/fsck"; status=1; fi
if [ "$(debugfs -R 'cat /bb' "$work/part.img" 2>/dev/null | md5sum)" = "$(md5sum < build/root/bin/busybox)" ]; then
    echo 'ok    host: bb'
else
    echo 'FAIL  host: bb'
    status=1
fi
if [ $status != 0 ]; then echo '--- transcript'; cat "$out"; fi
exit $status
