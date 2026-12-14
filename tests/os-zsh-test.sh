#!/bin/sh
# Boots the OS kernel into zsh (init=/bin/zsh), types a session into it
# over the serial port, and checks the transcript, its escape sequences
# taken out: the files in memory (redirection, appending, mkdir, mv, rm,
# a hole, copy-on-write of a module's file), scripts with #! and without,
# pipelines of busybox programs, a background job, Ctrl-C for the program
# in the foreground, job control (Ctrl-Z, bg, fg, killing a stopped job),
# and the history file. Needs build/os.bin and
# build/root with zsh and busybox (user/build.sh).
set -u
cd "$(dirname "$0")/.."
out=$(mktemp)
trap 'rm -f "$out"' EXIT
{
sleep 5
for line in \
    'cd /tmp; echo hello > a; echo world >> a; cat a; wc -c < a' \
    'mkdir -p d/e && mv a d/e/b && ls -R /tmp | tr "\n" " "; echo' \
    'seq 1 20000 > big; wc -l < big; tail -1 big' \
    'dd if=/dev/zero of=z bs=1 count=1 seek=9999 2>/dev/null; wc -c < z; od -An -c z | head -1' \
    'rm -r big z d; rmdir nosuch 2>&1; ls -A /tmp | wc -l' \
    'echo extra >> /etc/motd; tail -1 /etc/motd' \
    "printf '#!/bin/zsh\\nprint zsh script \$1 \$((2**10))\\n' > s1; chmod +x s1; ./s1 arg" \
    "printf '#!/bin/busybox ash\\necho ash script \$0\\n' > s2; chmod +x s2; ./s2" \
    "printf 'echo bsh script\\n' > s3; chmod +x s3; ./s3; echo status \$?" \
    'ls /bin | grep -c zsh; echo ab cd | awk "{print \$2 \$1}" | sed s/c/C/' \
    'spin bg 2 &' \
    'wait; echo waited' \
    'spin fg 100'
do
    printf '%s\r' "$line"
    sleep 1.5
done
sleep 1
printf '\003'
sleep 1
printf '%s\r' 'echo after $?'
sleep 1.5
printf '%s\r' 'spin z 100'                 # Ctrl-Z, then bg and fg
sleep 2
printf '\032'
sleep 1
for line in 'jobs' 'bg' 'fg'; do
    printf '%s\r' "$line"
    sleep 1.5
done
printf '\003'
sleep 1
for line in 'spin k 100 &' 'kill -STOP %1; sleep 0.3; kill %1; sleep 0.3; echo killed' 'sleep 0.3; echo slept' 'fc -l -3 | wc -l; [[ -s /root/.zsh_history ]] && echo history kept' 'exit'; do
    printf '%s\r' "$line"
    sleep 1.5
done
printf '%s\n' 'mem' 'halt'
} |
    INIT=/bin/zsh timeout 90 ./os-run.sh 2>&1 | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | tr -d '\r\017' > "$out"
status=0
check() {
    if grep -aqF -- "$1" "$out"; then printf 'ok    zsh: %s\n' "$1"; else printf 'FAIL  zsh: %s\n' "$1"; status=1; fi
}
check 'hello'
check 'world'
check '12'
check '/tmp: d  /tmp/d: e  /tmp/d/e: b'
check '20000'
check '10000'
check '\0  \0  \0'
check "rmdir: 'nosuch': No such file or directory"
check 'extra'
check 'zsh script arg 1024'
check 'ash script ./s2'
check 'bsh script'
check 'status 0'
check 'Cdab'
check 'bg 2 ('
check 'waited'
check 'fg 1 ('
check '^C'
check 'after 130'
check 'zsh: suspended  spin z 100'
check '[1]  + suspended  spin z 100'
check '[1]  + continued  spin z 100'
check 'terminated  spin k 100'
check 'slept'
check 'history kept'
check 'kernel> mem'
if [ $status != 0 ]; then echo '--- transcript'; cat "$out"; fi
exit $status
