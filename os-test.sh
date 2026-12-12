#!/bin/sh
# Boots the OS kernel, types a session into its console and checks the
# transcript. Needs build/os.bin (KERNEL=os ./build.sh) and build/user
# (user/build.sh, with BHOPC set for bhello).
set -u
cd "$(dirname "$0")"
out=$(mktemp)
trap 'rm -f "$out"' EXIT
printf '%s\n' \
    'mem' \
    'hello one "two words"' \
    'upper' 'quiet' 'Loud' "$(printf '\004')" \
    'upper' "$(printf 'oops\003')" \
    'crash deep' 'crash' 'crash div' 'crash ill' \
    'hello-glibc' \
    'ld-linux-x86-64.so.2 ./hello-glibc direct' \
    'ld-linux-x86-64.so.2 --list ./hello-glibc' \
    'bhello' \
    'strace hello' \
    'nosuch' \
    'mem' 'halt' |
    timeout 60 ./os-run.sh 2>&1 | tr -d '\r' > "$out"
status=0
check() {
    if grep -qF -- "$1" "$out"; then echo "ok    $1"; else echo "FAIL  $1"; status=1; fi
}
check 'Hello from a static musl program on BunnyHopper 0.1 (x86_64)!'
check 'argv[2] = "two words"'
check 'allocated 599500 bytes in 1000 blocks, and 8 MiB (2048 pages touched)'
check '[exit 3]'
check 'QUIET'
check 'LOUD'
check '2 lines'
check '^C'
check '[exit 130]'
check 'recursed 4000 times'
check 'crash: segmentation fault at 0x0'
check '[exit 139]'
check 'crash: division by zero'
check '[exit 136]'
check 'crash: illegal instruction'
check '[exit 132]'
check 'Hello from a dynamically linked glibc program on BunnyHopper'
check 'argv[1] = "direct"'
check 'libc.so.6 => '
check 'Hello from a BunnyHopper program! 1 + ... + 1000 = 500500'
check '[12(0x0'
check '[231(3)]'
check 'nosuch: not found'
check 'bye'
# Every program's memory came back: the last `mem` matches the first.
first=$(grep '^memory:' "$out" | sed -n 2p)
last=$(grep '^memory:' "$out" | tail -1)
if [ -n "$first" ] && [ "$first" = "$last" ]; then echo "ok    no memory lost: $last"; else echo "FAIL  memory: $first / $last"; status=1; fi
[ $status = 0 ] || { echo "--- transcript"; cat "$out"; }
exit $status
