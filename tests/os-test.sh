#!/bin/sh
# Boots the OS kernel, types a session into its console and checks the
# transcript: first into /bin/sh (bsh, the shell in BunnyHopper), then,
# after its exit, into the kernel monitor. It starts with programs running
# at once: two busy ones whose lines interleave, and a Ctrl-C, typed after
# a pause so that the program is running, which ends the program in the
# foreground but not the job in the background. Then the PS/2 keyboard,
# with os-keys-test.py, zsh with os-zsh-test.sh, disks with os-ext2-test.sh, a USB stick with os-usb-test.sh, SATA with os-sata-test.sh, USB hotplug
# with os-hotplug-test.py, the mouse's wheel with os-mouse-test.sh, Weston with os-weston-test.sh, the network
# with os-net-test.sh, bhopc on the OS with os-toolchain-test.sh and sound with
# os-sound-test.sh; and the first kernel on a Raspberry Pi 4 with
# arm64-test.sh. Needs build/os.bin (KERNEL=os ./build.sh), build/root
# (user/build.sh, with BHOPC set), build/toolchain.img (user/toolchain.sh),
# build/arm64 (ARCH=arm64 ./build.sh) and build/qemu (tools/build-qemu.sh).
set -u
cd "$(dirname "$0")/.."
out=$(mktemp)
trap 'rm -f "$out"' EXIT
{
printf '%s\n' 'spin a 3 &' 'spin b 3 &' 'jobs' 'wait' 'spin job 100 &' 'spin fg 100'
sleep 3
printf '\003'
sleep 0.5
printf '%s\n' 'jobs' 'kill %1' 'wait' \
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
    'capture hello a' 'ls /bin | upper' 'echo "x|y" z | upper' 'spin s 3 | upper' 'ls | crash' \
    'cat &' 'wait' \
    'sh' 'echo nested' 'hello deeper' 'exit' \
    'fbbunny 1' \
    'nosuch' \
    'exit' \
    'strace hello' 'nosuch' 'unix' 'kms' 'pty' 'inet' 'epollet' 'cputime' 'jit' 'mem' 'halt'
} |
    timeout 90 ./os-run.sh 2>&1 | tr -d '\r' > "$out"
status=0
check() {
    if grep -qF -- "$1" "$out"; then echo "ok    $1"; else echo "FAIL  $1"; status=1; fi
}
check_re() {
    if grep -qE -- "$1" "$out"; then echo "ok    $2"; else echo "FAIL  $2"; status=1; fi
}
check_re '^\[2\] [0-9]+ spin$' 'two jobs listed'        # pids 2 and 3, or 3 and 4 if bsh's stdin reactor thread took 2
check_re '^\[2\] done: spin \(pid [0-9]+\)$' 'the second job done'
# Interleaved: b's first line before a's last.
first_b=$(grep -n '^b 1 (' "$out" | head -1 | cut -d: -f1)
last_a=$(grep -n '^a 3 (' "$out" | head -1 | cut -d: -f1)
if [ -n "$first_b" ] && [ -n "$last_a" ] && [ "$first_b" -lt "$last_a" ]; then
    echo "ok    a and b ran at once"
else
    echo "FAIL  a and b ran at once"; status=1
fi
check '[spin killed by signal 2]'
check_re '^\[1\] [0-9]+ spin$' 'the job lives on after Ctrl-C'   # pid 4, or 5 if bsh's stdin reactor thread took 4
check '[spin killed by signal 15]'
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
check 'out 3:   argv[1] = "a"'
check 'of errors; exit status 3'
check 'CAPTURE'
check 'X|Y Z'
check 'S 3 ('
check '[1] done: cat (pid'
check 'nested'
check 'argv[1] = "deeper"'
check 'fbbunny: '
check 'bsh: nosuch: not found'
check 'kernel monitor: type help'
check '12(0x0'
check '231(3)]'
check 'nosuch: not found'
check 'bye'
# Unix sockets, memfd and shared mappings, eventfd, timerfd, signalfd
# (user/unix.c): its checks, then its pages back with the rest below.
check 'unix: ok SO_PEERCRED'
check 'unix: ok MAP_SHARED: a child'
check 'unix: ok mremap: a shared memfd mapping grown, the fd closed'
check 'unix: all ok'
# Mode setting on the Bochs display (user/kms.c): dumb buffers, a mode,
# page flips with their events.
check 'kms: ok the plane: primary'
check 'kms: ok page flips at 60 a second'
check 'kms: all ok'
# Pseudo-terminals (user/pty.c): the line discipline, signals, hang-ups,
# a shell in one.
check 'pty: ok Ctrl-C: SIGINT to the foreground process group'
check 'pty: ok forkpty: ash in it, its output'
check 'pty: all ok'
# TCP and UDP on the loopback (user/inet.c), and the card set up by DHCP
# on QEMU's user network.
check 'net: 10.0.2.15/24 via 10.0.2.2, DNS 10.0.2.3'
check 'inet: ok 4 MiB through, the sum right'
check 'inet: ok not blocking: POLLERR, SO_ERROR ECONNREFUSED'
check 'epollet: eventfd 1 1 0 pipe 1 1 0 socket 1 1 0'        # each write an edge, as Linux has it
check 'cputime: all ok'                                          # CPU time: the process's, its threads', its children's
check 'jit: 42 7'                                                # code written, made executable, run: a JIT's
check 'inet: ok to a closed port: ECONNREFUSED (ICMP)'
check 'inet: ok netlink: links dumped, then NLMSG_DONE'
check 'inet: ok netlink: a request it doesn'"'"'t serve: NLMSG_ERROR EOPNOTSUPP'
check 'inet: all ok'
# Every program's memory came back: the `mem` at the end matches the boot.
first=$(grep '^memory:' "$out" | head -1)
last=$(grep '^memory:' "$out" | tail -1)
if [ -n "$first" ] && [ "$first" = "$last" ]; then echo "ok    no memory lost: $last"; else echo "FAIL  memory: $first / $last"; status=1; fi
[ $status = 0 ] || { echo "--- transcript"; cat "$out"; }
tests/os-keys-test.py || status=1
tests/os-zsh-test.sh || status=1
tests/os-ext2-test.sh || status=1
tests/os-usb-test.sh || status=1
tests/os-sata-test.sh || status=1
tests/os-net-test.sh || status=1
tests/os-hotplug-test.py || status=1
tests/os-mouse-test.sh || status=1
tests/os-weston-test.sh || status=1
tests/os-toolchain-test.sh || status=1
tests/os-sound-test.sh || status=1
tests/arm64-test.sh || status=1
exit $status
