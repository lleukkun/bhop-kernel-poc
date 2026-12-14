#!/bin/sh
# Adds Weston 13, the Wayland compositor, to the file tree in ../build/root
# (run after build.sh): Ubuntu 24.04's packages, pinned and checked, with
# the libraries they need copied from this machine (which must be Ubuntu
# 24.04 too, for them to match). The packages are fetched once into
# ../build/debs.
#
# ARCH=arm64: to the Raspberry Pi's tree, ../build/arm64/root (after
# ARCH=arm64 build.sh), with Weston and every library it needs from
# Ubuntu's arm64 packages (../tools/arm64-debs.lock): the libraries found
# by each file's NEEDED, as there is no ldd for AArch64 here.
#
# On the OS:  weston-headless &   then   wl weston-simple-shm
# Or boot straight into the desktop: ./os-desktop.sh
set -eu
cd "$(dirname "$0")"
if [ "${ARCH:-x86}" = arm64 ]; then
    root=../build/arm64/root
    triple=aarch64-linux-gnu
    debs=../build/arm64/debs
    x=../build/arm64/weston
    ../tools/fetch-arm64-debs.sh
    rm -rf "$x"
    mkdir -p "$x"
    for p in weston libweston-13-0 libseat1; do cp -a "$debs/$p/." "$x/"; done
else
    root=../build/root
    triple=x86_64-linux-gnu
    debs=../build/debs
    x=../build/weston
    mkdir -p "$debs"
    check() {
        printf '%s  %s\n' "$1" "$debs/$2" | sha256sum -c --quiet -
    }
    fetch() {                       # package, version, file, sha256
        if [ ! -f "$debs/$3" ]; then
            (cd "$debs" && apt-get download "$1=$2")
        fi
        check "$4" "$3"
    }
    fetch weston 13.0.0-4build3 weston_13.0.0-4build3_amd64.deb \
        bcf6f344c6d5bede9f3f601be1015b0550fa31dd8c7b3e51ac0fe34702dac73c
    fetch libweston-13-0 13.0.0-4build3 libweston-13-0_13.0.0-4build3_amd64.deb \
        ad6a150d0a21674a797091107617ddc9884a9c8b5a4edd1465636b419b05b88f
    fetch libseat1 0.8.0-1 libseat1_0.8.0-1_amd64.deb \
        d6b1e6f19609044a6fc5f69a01305f3b869b588927ab3074e8a1dcea8d1c394f
    rm -rf "$x"
    mkdir -p "$x"
    for d in "$debs"/*.deb; do dpkg-deb -x "$d" "$x"; done
fi

lib=usr/lib/$triple
mkdir -p "$root/usr/bin" "$root/usr/libexec" "$root/$lib/weston" "$root/$lib/libweston-13" "$root/usr/share/weston"
for p in weston weston-simple-shm weston-terminal weston-flower weston-clickdot; do
    cp -L "$x/usr/bin/$p" "$root/usr/bin/"
done
for p in weston-desktop-shell weston-keyboard; do
    cp -L "$x/usr/libexec/$p" "$root/usr/libexec/"
done
# Where weston looks: its own library by RUNPATH, the shells and backends
# by their full paths; libweston and libseat where the loader looks.
for m in libexec_weston.so.0 kiosk-shell.so desktop-shell.so; do
    cp -L "$x/$lib/weston/$m" "$root/$lib/weston/"
done
for m in headless-backend.so drm-backend.so; do
    cp -L "$x/$lib/libweston-13/$m" "$root/$lib/libweston-13/"
done
cp -L "$x/$lib/libweston-13.so.0" "$x/$lib/libseat.so.1" "$root/lib/$triple/"
cp -L "$x"/usr/share/weston/*.png "$root/usr/share/weston/"

# Every library these need that the tree doesn't have yet: from this
# machine, or on the Pi from the packages, until none is missing.
weston_files() {
    echo "$root"/usr/bin/weston* "$root"/usr/libexec/weston-* "$root/$lib"/weston/*.so* "$root/$lib"/libweston-13/*.so
}
if [ "$triple" = aarch64-linux-gnu ]; then
    ../tools/arm64-libs.sh -s "$root" "$root/lib/$triple" $(weston_files)
else
    xl=$(cd "$x/$lib" && pwd)
    for f in $(weston_files); do
        LD_LIBRARY_PATH="$xl:$xl/weston" ldd "$f" | awk '/=> \// { print $1, $3 }'
    done | sort -u | while read -r name path; do
        case "$path" in "$xl"/*) continue ;; esac
        [ -e "$root/lib/$triple/$name" ] || cp -L "$path" "$root/lib/$triple/$name"
    done
fi

# The keyboard description for a US layout (what xkbcommon reads to
# compile one), from this machine.
for f in compat/accessx compat/basic compat/caps compat/complete compat/iso9995 compat/ledcaps \
         compat/lednum compat/ledscroll compat/level5 compat/misc compat/mousekeys compat/xfree86 \
         keycodes/aliases keycodes/evdev rules/evdev symbols/inet symbols/keypad symbols/pc \
         symbols/srvr_ctrl symbols/us types/basic types/complete types/extra types/iso9995 \
         types/level5 types/mousekeys types/numpad types/pc; do
    mkdir -p "$root/usr/share/X11/xkb/$(dirname "$f")"
    cp -L "/usr/share/X11/xkb/$f" "$root/usr/share/X11/xkb/$f"
done

# libinput's device quirks, from this machine.
mkdir -p "$root/usr/share/libinput"
cp -L /usr/share/libinput/*.quirks "$root/usr/share/libinput/"

# Fonts for weston-terminal and the desktop shell's panel: DejaVu, from
# this machine (fonts-dejavu), and fontconfig told where they are.
mkdir -p "$root/usr/share/fonts/dejavu" "$root/etc/fonts"
for f in DejaVuSans DejaVuSans-Bold DejaVuSansMono DejaVuSansMono-Bold; do
    cp -L "/usr/share/fonts/truetype/dejavu/$f.ttf" "$root/usr/share/fonts/dejavu/"
done
cat > "$root/etc/fonts/fonts.conf" <<'XML'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <dir>/usr/share/fonts</dir>
  <cachedir>/tmp/fontconfig</cachedir>
  <alias><family>monospace</family><prefer><family>DejaVu Sans Mono</family></prefer></alias>
  <alias><family>sans-serif</family><prefer><family>DejaVu Sans</family></prefer></alias>
  <alias><family>serif</family><prefer><family>DejaVu Sans</family></prefer></alias>
</fontconfig>
XML

# Launchers in /bin, the only directory on the kernel's PATH (busybox's
# ash runs them).
cat > "$root/bin/weston-headless" <<'SH'
#!/bin/ash
# Weston with no screen: clients draw into memory, nothing shows.
mkdir -p /run/user/0
chmod 700 /run/user/0
export XDG_RUNTIME_DIR=/run/user/0 PATH=/bin:/usr/bin
exec /usr/bin/weston --backend=headless --renderer=pixman --shell=kiosk --socket=wayland-0 "$@"
SH
cat > "$root/bin/weston-drm" <<'SH'
#!/bin/ash
# Weston on the screen: the display (the PC's Bochs one, the Pi's
# framebuffer) as /dev/dri/card0, libseat opening devices itself (no
# seatd or logind).
mkdir -p /run/user/0
chmod 700 /run/user/0
export XDG_RUNTIME_DIR=/run/user/0 LIBSEAT_BACKEND=noop PATH=/bin:/usr/bin SHELL=/bin/ash HOME=/root
exec /usr/bin/weston --backend=drm --renderer=pixman --shell=kiosk --socket=wayland-0 --continue-without-input "$@"
SH
cat > "$root/bin/weston-desktop" <<'SH'
#!/bin/ash
# Weston on the screen with its desktop shell: a panel (a terminal to
# start, a clock), windows to move and resize.
mkdir -p /run/user/0
chmod 700 /run/user/0
export XDG_RUNTIME_DIR=/run/user/0 LIBSEAT_BACKEND=noop PATH=/bin:/usr/bin SHELL=/bin/ash HOME=/root
exec /usr/bin/weston --backend=drm --renderer=pixman --shell=desktop --socket=wayland-0 --continue-without-input "$@"
SH
mkdir -p "$root/usr/share/bunnyhopper"
cp ../assets/oslogo.png ../assets/bunny-icon.png "$root/usr/share/bunnyhopper/"
cat > "$root/bin/desktop" <<'SH'
#!/bin/ash
# Straight into the desktop at boot (./os-desktop.sh, or INIT=/bin/desktop
# KARGS=splash ./os-run.sh): Weston with its desktop shell, the logo on
# its background and on its panel a terminal, the BunnyHopper demo and,
# if its disk (user/firefox.sh) is /dev/hda, Firefox, which starts too.
# The kernel's splash screen (with KARGS=splash) is held, through
# /dev/splash, until Firefox's window is there (its startup checkpoints
# say its windows are restored), or Weston's if there is no Firefox. zsh
# on the console then. The compiler's disk (user/toolchain.sh), if it is
# /dev/hdb, is mounted on /opt/toolchain, and zsh has it on PATH.
# PulseAudio (user/pulse.sh) starts first, for Firefox's sound.
splash() { echo "$1" > /dev/splash 2>/dev/null; }
splash hold
splash '600 starting Weston'
mount -t ext2 -o ro /dev/hda /mnt 2>/dev/null || mount -t ext2 -o ro /dev/mmcblk0 /mnt 2>/dev/null
mkdir -p /opt/toolchain
mount -t ext2 -o ro /dev/hdb /opt/toolchain 2>/dev/null
if [ -x /bin/pulse ]; then
    /bin/pulse > /tmp/pulse.log 2>&1 &
fi
s=/usr/share/bunnyhopper
{
    printf '[core]\nidle-time=0\n\n[shell]\nbackground-color=0xff000000\n'
    printf 'background-image=%s/oslogo.png\nbackground-type=centered\npanel-position=top\nclock-format=minutes\n' $s
    printf '\n[launcher]\nicon=/usr/share/weston/icon_terminal.png\npath=/usr/bin/weston-terminal\n'
    if [ -x /mnt/run-firefox ]; then
        i=/mnt/firefox-24.png
        [ -f $i ] || i=/mnt/firefox/browser/chrome/icons/default/default16.png
        printf '\n[launcher]\nicon=%s\npath=/bin/firefox\ndisplayname=Firefox\n' $i
    fi
    printf '\n[launcher]\nicon=%s/bunny-icon.png\npath=/bin/wlbunny\ndisplayname=BunnyHopper\n' $s
} > /tmp/weston.ini
/bin/weston-desktop --config=/tmp/weston.ini > /tmp/weston.log 2>&1 &
n=0
while [ ! -S /run/user/0/wayland-0 ] && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
if [ -x /mnt/run-firefox ]; then
    n=0                                     # Firefox looks for PulseAudio once, as it starts
    while [ -x /bin/pulse ] && [ ! -S /run/user/0/pulse/native ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
    splash '700 starting Firefox'
    /bin/firefox &
    c=/tmp/ff-profile/sessionCheckpoints.json
    n=0
    until grep -qs final-ui-startup $c || [ $n -ge 600 ]; do sleep 0.1; n=$((n + 1)); done
    splash '850 opening its window'
    until grep -qs sessionstore-windows-restored $c || [ $n -ge 600 ]; do sleep 0.1; n=$((n + 1)); done
fi
splash done
export PATH=/bin:/usr/bin HOME=/root
exec /bin/zsh
SH
cat > "$root/bin/firefox" <<'SH'
#!/bin/ash
# Firefox from its disk (user/firefox.sh) on /dev/hda (the Pi's SD card),
# mounted on /mnt if it isn't, in the compositor on wayland-0: a launcher
# for the panel.
[ -x /mnt/run-firefox ] || mount -t ext2 -o ro /dev/hda /mnt 2>/dev/null || mount -t ext2 -o ro /dev/mmcblk0 /mnt
exec /mnt/run-firefox "$@" < /dev/null >> /tmp/firefox.log 2>&1
SH
cat > "$root/bin/wl" <<'SH'
#!/bin/ash
# A Wayland client (of /usr/bin, else of $PATH), for the compositor on
# wayland-0: wl weston-simple-shm, wl wlbunny
export XDG_RUNTIME_DIR=/run/user/0 WAYLAND_DISPLAY=wayland-0 PATH=/bin:/usr/bin SHELL=/bin/ash HOME=/root
p=$1
shift
if [ -x "/usr/bin/$p" ]; then p=/usr/bin/$p; fi
exec "$p" "$@"
SH
chmod +x "$root/bin/weston-headless" "$root/bin/weston-drm" "$root/bin/weston-desktop" "$root/bin/desktop" "$root/bin/firefox" "$root/bin/wl"
echo "weston: $(find "$root/usr" -type f | wc -l) files, $(du -sh "$root" | cut -f1) in the tree"
