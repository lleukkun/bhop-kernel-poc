#!/bin/sh
# Builds the file tree that the OS kernel boots with, in ../build/root
# (ARCH=arm64: ../build/arm64/root, below):
# - /bin/hello, upper, crash, fork, spin, unix, inet and kms: static Linux x86-64 binaries against musl,
#   with zig's C compiler (from PyPI, pinned);
# - /bin/hello-glibc and /bin/resolve: hello.c and resolve.c (glibc's
#   getaddrinfo and getifaddrs, through the kernel's netlink) linked
#   dynamically against this machine's glibc, with copies of its dynamic
#   loader (/lib64) and libraries (/lib/x86_64-linux-gnu, where the loader
#   looks first);
# - with $BHOPC set, BunnyHopper programs, built as usual (they link glibc
#   dynamically): /bin/sh (bsh.bhop, the shell), /bin/bhello and
#   /bin/fbbunny (../src/fbbunny.bhop, which shares the renderer with the
#   kernel demo) and /bin/wlbunny (../src/wlbunny.bhop: the same, in a Wayland
#   window);
# - /bin/zsh: this machine's zsh, with the libraries it needs beyond libc
#   (libcap, libtinfo), the modules it loads (zle, completion, ...), the
#   terminfo entries for TERM=linux (the console) and xterm (weston-terminal),
#   /etc/passwd and /etc/zsh/zshrc;
# - /bin/busybox, if this machine has a static one, with links for its
#   applets (ls, grep, sed, awk, vi, less, ...);
# - /etc/motd, /etc/hosts and /etc/nsswitch.conf (the kernel writes
#   /etc/resolv.conf when DHCP gives it a DNS server).
set -eu
cd "$(dirname "$0")"
# What zsh needs beyond itself, in either tree: the terminfo entries for
# TERM=linux (the console) and xterm (weston-terminal), /etc/passwd with
# zsh as root's shell, /etc/group and /etc/zsh/zshrc.
zsh_config() {
    mkdir -p "$root/usr/share/terminfo/l" "$root/usr/share/terminfo/x" "$root/etc/zsh"
    cp -L /usr/share/terminfo/l/linux "$root/usr/share/terminfo/l/"
    cp -L /usr/share/terminfo/x/xterm /usr/share/terminfo/x/xterm-256color "$root/usr/share/terminfo/x/"
    printf 'root:x:0:0:root:/root:/bin/zsh\n' > "$root/etc/passwd"
    printf 'root:x:0:\n' > "$root/etc/group"
    cat > "$root/etc/zsh/zshrc" <<'ZSHRC'
# zsh on BunnyHopper OS
PROMPT='%F{green}%n@bunnyhopper%f:%F{cyan}%~%f%# '
HISTSIZE=200 SAVEHIST=200 HISTFILE=/root/.zsh_history   # in memory, for as long as the machine runs
setopt inc_append_history hist_fcntl_lock
bindkey -e
# /usr/bin (Weston's, PulseAudio's programs), and bhopc and what it links
# with, from their disk (user/toolchain.sh) when it is mounted there.
path=($path /usr/bin /opt/toolchain/bin)
# Where Wayland's and PulseAudio's sockets are (/bin/weston-*, /bin/pulse).
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/0}
bindkey '\e[1~' beginning-of-line '\e[4~' end-of-line '\e[3~' delete-char
# No compinit: zsh's function library is not in the tree; Tab completes
# commands and files all the same.
ZSHRC
}

# Busybox's applets the trees link: the PC's busybox, if it has one, or
# the pinned arm64 one.
APPLETS="ash awk base64 basename bc cal cat chmod chown clear cmp cp cut date dc dd df diff dirname du \
         echo egrep env expand expr factor false fgrep find fold grep head hexdump id less ln ls md5sum \
         mkdir more mount mv nl nproc od paste printf readlink realpath reset rev rm rmdir sed seq \
         sha1sum sha256sum sleep sort stat strings stty sync tac tail tee test time timeout touch tr true \
         truncate tty umount uname uniq vi watch wc which whoami xargs xxd yes wget nc httpd nslookup \
         telnet"

# ARCH=arm64: the tree for the Raspberry Pi kernel, in ../build/arm64/root
# (build.sh links it into the image): the same, for AArch64, from Ubuntu's
# arm64 packages where the PC's come from this machine, and busybox's
# shell as /bin/sh (and bsh as /bin/bsh, with BHOPC).
if [ "${ARCH:-x86}" = arm64 ]; then
    root=../build/arm64/root
    lib=aarch64-linux-gnu
    rm -rf "$root"
    mkdir -p "$root/bin" "$root/etc" "$root/lib/$lib"
    CC="uvx --from ziglang==0.13.0 python -m ziglang cc -target aarch64-linux-musl -static -O2 -Wall -Wextra"
    for p in hello upper crash fork spin unix inet kms evtest pty tone epollet cputime jit; do
        $CC -o "$root/bin/$p" "$p.c"
    done
    # Ubuntu's arm64 packages, pinned (../tools/arm64-debs.lock): glibc for
    # hello-glibc and resolve (built against it by zig, as the PC's are
    # against the host's), zsh and its libraries, and static busybox, with
    # its shell as /bin/sh.
    ../tools/fetch-arm64-debs.sh
    debs=../build/arm64/debs
    GCC="uvx --from ziglang==0.13.0 python -m ziglang cc -target aarch64-linux-gnu.2.39 -O2 -Wall -Wextra"
    $GCC -o "$root/bin/hello-glibc" hello.c
    $GCC -o "$root/bin/resolve" resolve.c
    cp -L "$debs/libc6/usr/lib/ld-linux-aarch64.so.1" "$root/lib/"
    for l in libc6/usr/lib/$lib/libc.so.6 libc6/usr/lib/$lib/libm.so.6 libc6/usr/lib/$lib/libpthread.so.0 \
             libgcc-s1/usr/lib/$lib/libgcc_s.so.1 \
             libcap2/usr/lib/$lib/libcap.so.2 libtinfo6/usr/lib/$lib/libtinfo.so.6; do
        cp -L "$debs/$l" "$root/lib/$lib/"
    done
    # BunnyHopper's programs, with BHOPC: its C backend's, compiled and
    # linked by zig against the same glibc (bhopc's native backend makes
    # AArch64 objects, but links only the host's programs). zig's own
    # unwinder for the runtime's, and an empty libatomic, as zig has its
    # atomics built in. bsh as /bin/bsh: /bin/sh stays busybox's, POSIX.
    if [ -n "${BHOPC:-}" ]; then
        stub=../build/arm64/stub
        mkdir -p "$stub"
        rm -f "$stub/libatomic.a"
        ar rcs "$stub/libatomic.a"
        stub=$(cd "$stub" && pwd)
        bc() {          # output, source
            CC="uvx --from ziglang==0.13.0 python -m ziglang cc -target aarch64-linux-gnu.2.39 -L$stub -lunwind" \
                "$BHOPC" build --opt=3 --backend=c --target=aarch64-linux -o "$1" "$2"
        }
        bc "$root/bin/bsh" bsh.bhop
        bc "$root/bin/bhello" bhello.bhop
        bc "$root/bin/capture" capture.bhop
        (cd .. && bc build/arm64/root/bin/wlbunny src/wlbunny.bhop)
    fi
    cp -L "$debs/zsh/bin/zsh" "$root/bin/zsh"
    moddir=/usr/lib/$lib/zsh/5.9
    mkdir -p "$root$moddir/zsh"
    for m in zle complete compctl complist computil parameter zutil terminfo termcap \
             langinfo rlimits stat system datetime mathfunc zleparameter; do
        cp -L "$debs/zsh$moddir/zsh/$m.so" "$root$moddir/zsh/"
    done
    zsh_config
    cp "$debs/busybox-static/usr/bin/busybox" "$root/bin/busybox"
    for a in sh $APPLETS; do
        ln -s busybox "$root/bin/$a"
    done
    printf '127.0.0.1 localhost\n::1 localhost\n' > "$root/etc/hosts"
    printf 'hosts: files dns\n' > "$root/etc/nsswitch.conf"
    printf 'Welcome to BunnyHopper OS, on a Raspberry Pi.\n' > "$root/etc/motd"
    echo "built $(cd "$root" && find . -type f | sort | tr '\n' ' ')and $(cd "$root" && find . -type l | wc -l) links"
    exit 0
fi
root=../build/root
rm -rf "$root"
mkdir -p "$root/bin" "$root/etc" "$root/lib/x86_64-linux-gnu"
CC="uvx --from ziglang==0.13.0 python -m ziglang cc -target x86_64-linux-musl -static -O2 -Wall -Wextra"
for p in hello upper crash fork spin unix inet kms evtest pty tone epollet cputime jit; do
    $CC -o "$root/bin/$p" "$p.c"
done
cc -O2 -Wall -Wextra -o "$root/bin/hello-glibc" hello.c
cc -O2 -Wall -Wextra -o "$root/bin/resolve" resolve.c
interp=$(readelf -lW "$root/bin/hello-glibc" | sed -n 's/.*interpreter: \(.*\)]/\1/p')
mkdir -p "$root$(dirname "$interp")"
cp -L "$interp" "$root$interp"
for lib in libc.so.6 libm.so.6 libgcc_s.so.1; do
    cp -L "$(cc -print-file-name=$lib)" "$root/lib/x86_64-linux-gnu/"
done
if [ -n "${BHOPC:-}" ]; then
    "$BHOPC" build --opt=3 -o "$root/bin/sh" bsh.bhop
    "$BHOPC" build --opt=3 -o "$root/bin/bhello" bhello.bhop
    "$BHOPC" build --opt=3 -o "$root/bin/capture" capture.bhop
    (cd .. && "$BHOPC" build --opt=3 -o build/root/bin/fbbunny src/fbbunny.bhop)
    (cd .. && "$BHOPC" build --opt=3 -o build/root/bin/wlbunny src/wlbunny.bhop)
fi
zsh=$(command -v zsh || true)
if [ -n "$zsh" ]; then
    cp -L "$zsh" "$root/bin/zsh"
    for lib in libcap.so.2 libtinfo.so.6; do
        cp -L "$(ldd "$zsh" | sed -n "s|.*$lib => \(/[^ ]*\).*|\1|p")" "$root/lib/x86_64-linux-gnu/"
    done
    # The modules, where zsh was built to look for them.
    moddir=$(zsh -fc 'print -r -- $module_path[1]')
    mkdir -p "$root$moddir/zsh"
    for m in zle complete compctl complist computil parameter zutil terminfo termcap \
             langinfo rlimits stat system datetime mathfunc zleparameter; do
        cp -L "$moddir/zsh/$m.so" "$root$moddir/zsh/"
    done
    zsh_config
fi
# Busybox, if this machine has it static, and its applets as links (the
# kernel gets them as more paths of its module: see os-run.sh).
busybox=$(command -v busybox || true)
if [ -n "$busybox" ] && file -L "$busybox" | grep -q 'statically linked'; then
    cp -L "$busybox" "$root/bin/busybox"
    for a in $APPLETS; do
        ln -s busybox "$root/bin/$a"
    done
fi
printf '127.0.0.1 localhost\n::1 localhost\n' > "$root/etc/hosts"
printf 'hosts: files dns\n' > "$root/etc/nsswitch.conf"
cat > "$root/etc/motd" <<'MOTD'
Welcome to BunnyHopper OS. This is bsh, a shell in BunnyHopper.
Try: help, ls -l /bin, cd /lib, cat /etc/motd, hello, fbbunny.
MOTD
echo "built $(cd "$root" && find . -type f | sort | tr '\n' ' ')and $(cd "$root" && find . -type l | wc -l) links"
