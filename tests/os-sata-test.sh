#!/bin/sh
# SATA: boots the OS kernel into zsh with a disk on an AHCI controller
# (sda), a GPT on it and ext2 in its partition, and over the serial port
# reads and writes files on it, then writes and reads raw megabytes past
# the file system's end with dd bs=1M, which go to the disk as queued
# commands (NCQ), and reads the whole disk. The kernel monitor's disks
# must show commands queued at once; e2fsck must find the file system
# clean; what dd wrote and read must be what the host finds. Needs
# build/os.bin and build/root with zsh and busybox (user/build.sh),
# mkfs.ext2, e2fsck, debugfs and sfdisk.
set -u
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tree"
printf 'hello from sata\n' > "$work/tree/sata.txt"
seq 1 300000 > "$work/tree/seq.txt"
truncate -s 40M "$work/sata.img"
printf 'label: gpt\nstart=2048, type=L\n' | sfdisk -q "$work/sata.img"
mkfs.ext2 -q -F -b 4096 -L sata -E offset=1048576 -d "$work/tree" "$work/sata.img" 36M
seq 1 200000 | head -c 1000000 > "$work/raw"
out=$work/out
{
sleep 5
for line in \
    'mount -t ext2 /dev/sda1 /mnt && cat /mnt/sata.txt; md5sum /mnt/seq.txt | cut -c1-32' \
    'cp /bin/busybox /mnt/bb && cmp /bin/busybox /mnt/bb && echo copied; umount /mnt; echo unmounted $?' \
    'seq 1 200000 | head -c 1000000 > /tmp/raw; dd if=/tmp/raw of=/dev/sda1 bs=1M seek=37 2>&1 | tail -1' \
    'dd if=/dev/sda1 bs=1M skip=37 count=1 2>/dev/null | head -c 1000000 | md5sum | cut -c1-32' \
    'dd if=/dev/sda bs=1M 2>/dev/null | md5sum | cut -c1-32' \
    'exit'
do
    printf '%s\r' "$line"
    sleep 3
done
printf '%s\n' 'disks' 'halt'
sleep 2
} |
    SATA=$work/sata.img INIT=/bin/zsh timeout 90 ./os-run.sh 2>&1 |
    sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r\017' > "$out"
status=0
check() {
    if grep -aqF -- "$1" "$out"; then printf 'ok    sata: %s\n' "$1"; else printf 'FAIL  sata: %s\n' "$1"; status=1; fi
}
check 'sda: QEMU HARDDISK, NCQ 32, 40 MiB'
check 'sda1: 38 MiB'
check 'hello from sata'
check "$(seq 1 300000 | md5sum | cut -c1-32)"
check 'copied'
check 'unmounted 0'
check '0+1 records out'
check "$(md5sum < "$work/raw" | cut -c1-32)"
check "$(md5sum < "$work/sata.img" | cut -c1-32)"
if grep -aqE 'most queued ([2-9]|[1-9][0-9])' "$out"; then echo 'ok    sata: commands queued at once'; else echo 'FAIL  sata: commands queued at once'; status=1; fi
if grep -aqE 'sata [1-9]' "$out"; then echo 'ok    sata: by interrupts'; else echo 'FAIL  sata: by interrupts'; status=1; fi
check 'bye'
dd if="$work/sata.img" of="$work/part.img" bs=1M skip=1 count=36 2>/dev/null
if e2fsck -fn "$work/part.img" > "$work/fsck" 2>&1; then echo 'ok    host: e2fsck'; else echo 'FAIL  host: e2fsck'; cat "$work/fsck"; status=1; fi
if [ "$(debugfs -R 'cat /bb' "$work/part.img" 2>/dev/null | md5sum)" = "$(md5sum < build/root/bin/busybox)" ]; then
    echo 'ok    host: bb'
else
    echo 'FAIL  host: bb'
    status=1
fi
if cmp -s -n 1000000 -i $((38 * 1048576)):0 "$work/sata.img" "$work/raw"; then echo 'ok    host: raw'; else echo 'FAIL  host: raw'; status=1; fi
if [ $status != 0 ]; then echo '--- transcript'; cat "$out"; fi
exit $status
