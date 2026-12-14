#!/bin/sh
# Disks and ext2: makes four disk images on the host with mkfs.ext2, boots
# the OS kernel into zsh with them as hda (the whole disk, 1 KiB blocks),
# hdb (an MBR partition, 4 KiB blocks), hdc (a GPT with two partitions)
# and hdd (behind QEMU's blkdebug, which fails every write to one file's
# data), and over the serial port reads them, runs programs and a script
# from one, writes (files of megabytes, and a file cut short and grown,
# which must read as zeros where it grew), copies, renames, links and
# removes, mounts a disk
# twice, unmounts and mounts again, and rewrites the file whose writes
# fail. Then e2fsck must find every file system clean, debugfs must find
# what was written, and the file whose rewrite failed must be as it was.
# The IDE disks go by bus-master DMA; a last boot with noidedma reads and
# writes hda by PIO.
# Needs build/os.bin and build/root with zsh and busybox (user/build.sh),
# mkfs.ext2, e2fsck, debugfs and sfdisk.
set -u
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
tree=$work/tree
mkdir -p "$tree/sub/deep" "$tree/bin"
printf 'hello from ext2\n' > "$tree/hello.txt"
seq 1 50000 > "$tree/sub/numbers.txt"
head -c 300000 /dev/urandom > "$tree/sub/deep/random.bin"
cp build/root/bin/hello "$tree/bin/hello"
printf '#!/bin/busybox ash\necho script on disk: $0 $1\n' > "$tree/bin/script"
chmod +x "$tree/bin/script"
ln -s sub/numbers.txt "$tree/numbers"
sums=$(cd "$tree" && md5sum sub/numbers.txt sub/deep/random.bin)
mkfs.ext2 -q -F -b 1024 -L one -d "$tree" "$work/hda.img" 32M
# hdb: a partition from 1 MiB on
truncate -s 17M "$work/hdb.img"
printf 'start=2048, type=83\n' | sfdisk -q "$work/hdb.img"
mkdir -p "$work/tree2"
printf 'on a partition\n' > "$work/tree2/part.txt"
mkfs.ext2 -q -F -b 4096 -L two -E offset=1048576 -d "$work/tree2" "$work/hdb.img" 16M
# hdc: a GPT, partitions 1 and 2 from 1 MiB and 5 MiB, 4 MiB each
truncate -s 10M "$work/hdc.img"
printf 'label: gpt\nstart=2048, size=8192, type=L\nstart=10240, size=8192, type=L\n' | sfdisk -q "$work/hdc.img"
mkdir -p "$work/tree3"
printf 'gpt partition two\n' > "$work/tree3/gpt.txt"
mkfs.ext2 -q -F -b 4096 -L three -E offset=1048576 "$work/hdc.img" 4M
mkfs.ext2 -q -F -b 1024 -L four -E offset=5242880 -d "$work/tree3" "$work/hdc.img" 4M
# hdd: writes to old.txt's first block fail
mkdir -p "$work/tree4"
printf 'the old contents\n' > "$work/tree4/old.txt"
mkfs.ext2 -q -F -b 1024 -L five -d "$work/tree4" "$work/hdd.img" 4M
old_block=$(debugfs -R 'bmap /old.txt 0' "$work/hdd.img" 2>/dev/null)
printf '[inject-error]\nevent = "write_aio"\niotype = "write"\nerrno = "5"\nsector = "%s"\n' $((old_block * 2)) > "$work/hdd.conf"
out=$work/out
{
sleep 5
for line in \
    'mount -t ext2 /dev/hda /mnt && cd /mnt && ls' \
    'mkdir /tmp/q; mount -t ext2 /dev/hda /tmp/q 2>&1 | grep -o "resource busy"' \
    'cat hello.txt; md5sum sub/numbers.txt sub/deep/random.bin | sed "s/ .*//"' \
    'tail -1 numbers; readlink numbers' \
    'bin/hello disk; bin/script one' \
    'echo first > new.txt; echo second >> new.txt; cat new.txt' \
    'cp /bin/busybox bb; cmp bb /bin/busybox && echo copied' \
    'mkdir -p d1/d2; echo deep > d1/d2/f; mv d1 moved; cat moved/d2/f' \
    'rmdir moved 2>&1 | grep -c "not empty"' \
    'rm sub/numbers.txt; mv hello.txt sub/hi.txt; ls sub | tr "\n" " "; echo' \
    'ln -s sub/hi.txt link; cat link; ln sub/hi.txt hard; stat -c "%h links" hard' \
    'chmod 600 new.txt; touch -d "2020-01-02 03:04:05" new.txt; ls -l new.txt | cut -c1-10,44-' \
    'seq 1 200000 > big.txt; wc -l < big.txt; truncate -s 1000 big.txt; wc -c < big.txt' \
    'echo from memory > /tmp/m; mv /tmp/m moved/m; cat moved/m; ls /tmp | grep -c "^m$"' \
    'seq 1 1500000 > large.txt; wc -l < large.txt; md5sum large.txt | cut -c1-32' \
    'seq 1 2500000 > /tmp/huge; tail -1 /tmp/huge; rm /tmp/huge' \
    'seq 1 3000 > t; truncate -s 100 t; truncate -s 9000 t; tail -c 100 t | od -An -c | head -1' \
    'df . | tail -1 | cut -c1-20; grep /mnt /proc/mounts' \
    'cd /; umount /mnt; echo unmounted $?' \
    'mount -t ext2 /dev/hda /tmp/q && ls /tmp/q | grep -c new.txt; umount /tmp/q' \
    'mount -t ext2 -o ro /dev/hda /mnt; cat /mnt/new.txt /mnt/moved/m; echo x > /mnt/y' \
    'umount /mnt; mkdir /tmp/p; mount -t ext2 /dev/hdb1 /tmp/p && cat /tmp/p/part.txt' \
    'echo written > /tmp/p/w.txt; umount /tmp/p; echo done $?' \
    'ls /dev | grep hdc | tr "\n" " "; echo; mount -t ext2 /dev/hdc2 /tmp/p && cat /tmp/p/gpt.txt' \
    'echo on gpt > /tmp/p/g2.txt; umount /tmp/p; echo gpt done $?' \
    'mount -t ext2 /dev/hdd /tmp/p && cat /tmp/p/old.txt' \
    'echo replaced | dd of=/tmp/p/old.txt conv=fsync 2>&1 | grep -o "I/O error"' \
    'umount /tmp/p; echo failed done $?' \
    'exit'
do
    printf '%s\r' "$line"
    sleep 2
done
printf '%s\n' 'disks' 'halt'
sleep 2
} |
    DISK=$work/hda.img DISK2=$work/hdb.img DISK3=$work/hdc.img DISK4="blkdebug:$work/hdd.conf:$work/hdd.img" \
    INIT=/bin/zsh timeout 150 ./os-run.sh 2>&1 |
    sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r\017' > "$out"
status=0
check() {
    if grep -aqF -- "$1" "$out"; then printf 'ok    ext2: %s\n' "$1"; else printf 'FAIL  ext2: %s\n' "$1"; status=1; fi
}
check_host() {
    if [ "$2" = "$3" ]; then printf 'ok    host: %s\n' "$1"; else printf 'FAIL  host: %s (%s, wanted %s)\n' "$1" "$2" "$3"; status=1; fi
}
check 'hda: QEMU HARDDISK, 32 MiB, bus-master DMA'
check 'hdb1: 16 MiB'
check 'hdc2: 4 MiB'
check 'resource busy'
check 'hello from ext2'
for s in $(printf '%s\n' "$sums" | sed 's/ .*//'); do check "$s"; done
check 'sub/numbers.txt'
check 'Hello from a static musl program on BunnyHopper'
check 'script on disk: bin/script one'
check 'second'
check 'copied'
check 'deep'
check '1'
check 'deep hi.txt'
check '2 links'
check '-rw------- Jan  2  2020 new.txt'
check '200000'
check '1000'
check 'from memory'
check '1500000'
check "$(seq 1 1500000 | md5sum | cut -c1-32)"
check '2500000'
check '\0  \0  \0  \0'
check '/dev/hda /mnt ext2 rw 0 0'
check 'unmounted 0'
check 'read-only file system'
check 'on a partition'
check 'done 0'
check 'hdc hdc1 hdc2'
check 'gpt partition two'
check 'gpt done 0'
check 'the old contents'
check 'I/O error'
check 'failed done 0'
check 'bye'
fsck() {
    if e2fsck -fn "$@" > "$work/fsck" 2>&1; then printf 'ok    host: e2fsck %s\n' "$1"; else printf 'FAIL  host: e2fsck %s\n' "$1"; cat "$work/fsck"; status=1; fi
}
fsck "$work/hda.img"
dd if="$work/hdb.img" of="$work/part.img" bs=1M skip=1 2>/dev/null
fsck "$work/part.img"
check_host 'new.txt' "$(debugfs -R 'cat /new.txt' "$work/hda.img" 2>/dev/null | tr '\n' ' ')" 'first second '
check_host 'bb' "$(debugfs -R 'cat /bb' "$work/hda.img" 2>/dev/null | md5sum)" "$(md5sum < build/root/bin/busybox)"
check_host 'large.txt' "$(debugfs -R 'cat /large.txt' "$work/hda.img" 2>/dev/null | md5sum)" "$(seq 1 1500000 | md5sum)"
check_host 't' "$(debugfs -R 'cat /t' "$work/hda.img" 2>/dev/null | md5sum)" "$({ seq 1 3000 | head -c 100; head -c 8900 /dev/zero; } | md5sum)"
check_host 'link' "$(debugfs -R 'stat /link' "$work/hda.img" 2>/dev/null | sed -n 's/^Fast link dest: "\(.*\)"/\1/p')" 'sub/hi.txt'
check_host 'w.txt' "$(debugfs -R 'cat /w.txt' "$work/part.img" 2>/dev/null)" 'written'
dd if="$work/hdc.img" of="$work/gpt1.img" bs=1M skip=1 count=4 2>/dev/null
dd if="$work/hdc.img" of="$work/gpt2.img" bs=1M skip=5 count=4 2>/dev/null
fsck "$work/gpt1.img"
fsck "$work/gpt2.img"
check_host 'g2.txt' "$(debugfs -R 'cat /g2.txt' "$work/gpt2.img" 2>/dev/null)" 'on gpt'
fsck "$work/hdd.img"
check_host 'old.txt kept' "$(debugfs -R 'cat /old.txt' "$work/hdd.img" 2>/dev/null)" 'the old contents'
check_host 'old.txt block' "$(debugfs -R 'bmap /old.txt 0' "$work/hdd.img" 2>/dev/null)" "$old_block"
if grep -aqE 'ide [1-9]' "$out" && grep -aqE 'hda: 32 MiB, DMA transfers [1-9]' "$out"; then
    echo 'ok    ide: DMA, by interrupts'
else
    echo 'FAIL  ide: DMA, by interrupts'
    status=1
fi
if [ $status != 0 ]; then echo '--- transcript'; cat "$out"; fi
# By PIO: hda read, written, and clean.
{
sleep 4
for line in \
    'mount -t ext2 /dev/hda /mnt && md5sum /mnt/large.txt | cut -c1-32; seq 1 30000 > /mnt/pio.txt; umount /mnt; echo pio $?' \
    'exit'
do
    printf '%s\r' "$line"
    sleep 4
done
printf '%s\n' 'halt'
sleep 2
} |
    DISK=$work/hda.img KARGS=noidedma INIT=/bin/zsh timeout 60 ./os-run.sh 2>&1 |
    sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r\017' > "$out"
check 'hda: QEMU HARDDISK, 32 MiB, PIO'
check "$(seq 1 1500000 | md5sum | cut -c1-32)"
check 'pio 0'
fsck "$work/hda.img"
check_host 'pio.txt' "$(debugfs -R 'cat /pio.txt' "$work/hda.img" 2>/dev/null | md5sum)" "$(seq 1 30000 | md5sum)"
if [ $status != 0 ]; then echo '--- transcript'; cat "$out"; fi
exit $status
