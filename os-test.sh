#!/bin/sh
# Boots the OS kernel, types a session into its console and checks the
# transcript: first into /bin/sh (bsh, the shell in BunnyHopper), then,
# after its exit, into the kernel monitor. Needs build/os.bin
# (KERNEL=os ./build.sh) and build/root (user/build.sh, with BHOPC set).
set -u
cd "$(dirname "$0")"
out=$(mktemp)
trap 'rm -f "$out"' EXIT
printf '%s\n' \
    'pwd' 'ls /' 'ls -l /bin' 'cd /lib' 'pwd' 'ls' 'cd x86_64-linux-gnu' 'cd ../..' 'pwd' 'cd /nowhere' \
    'cat /etc/motd' 'echo "two  spaces" kept' \
    'hello one "two words"' \
    'upper' 'quiet' 'Loud' "$(printf '\004')" \
    'upper' "$(printf 'oops\003')" \
    "$(printf 'typed then\003')" 'echo still here' \
    'crash deep' 'crash' 'crash div' 'crash ill' \
    'hello-glibc' \
    'cd /bin' '/lib64/ld-linux-x86-64.so.2 ./hello-glibc direct' \
    '/lib64/ld-linux-x86-64.so.2 --list ./hello-glibc' 'cd /' \
    'bhello' 'fork' \
    'sh' 'echo nested' 'hello deeper' 'exit' \
    'fbbunny 1' \
    'nosuch' \
    'exit' \
    'strace hello' 'nosuch' 'mem' 'halt' |
    timeout 90 ./os-run.sh 2>&1 | tr -d '\r' > "$out"
status=0
check() {
    if grep -qF -- "$1" "$out"; then echo "ok    $1"; else echo "FAIL  $1"; status=1; fi
}
check '/$ pwd'
check 'bin/    dev/    etc/    lib/    lib64/'
check '16304  hello-glibc'
check '/lib$ ls'
check '/lib/x86_64-linux-gnu$ cd ../..'
check 'cd: /nowhere: no such directory'
check 'Welcome to BunnyHopper OS'
check 'two  spaces kept'
check 'Hello from a static musl program on BunnyHopper 0.2 (x86_64)!'
check 'argv[2] = "two words"'
check 'allocated 599500 bytes in 1000 blocks, and 8 MiB (2048 pages touched)'
check '[hello exited with 3]'
check 'QUIET'
check 'LOUD'
check '2 lines'
check '[upper killed by signal 2]'
check 'still here'
check 'recursed 4000 times'
check 'crash: segmentation fault at 0x0'
check '[crash killed by signal 11]'
check 'crash: division by zero'
check '[crash killed by signal 8]'
check 'crash: illegal instruction'
check '[crash killed by signal 4]'
check 'Hello from a dynamically linked glibc program on BunnyHopper'
check 'argv[1] = "direct"'
check 'libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6'
check 'Hello from a BunnyHopper program! 1 + ... + 1000 = 500500'
check 'exited with 7; counter 1, heap "parent'"'"'s"'
check 'nested'
check 'argv[1] = "deeper"'
check 'fbbunny: '
check 'bsh: nosuch: spawn nosuch: no such file or directory'
check 'kernel monitor: type help'
check '12(0x0'
check '231(3)]'
check 'nosuch: not found'
check 'bye'
# Every program's memory came back: the `mem` at the end matches the boot.
first=$(grep '^memory:' "$out" | head -1)
last=$(grep '^memory:' "$out" | tail -1)
if [ -n "$first" ] && [ "$first" = "$last" ]; then echo "ok    no memory lost: $last"; else echo "FAIL  memory: $first / $last"; status=1; fi
[ $status = 0 ] || { echo "--- transcript"; cat "$out"; }
exit $status
