#!/bin/sh
# Adds PulseAudio, the sound server Firefox plays through, to the file
# tree in ../build/root (run after build.sh): Ubuntu 24.04's daemon,
# pinned and checked (fetched once into ../build/debs), with only the
# modules it is started with here (the OSS sink on the kernel's /dev/dsp,
# the native protocol on a socket, a null sink), and from this machine
# (Ubuntu 24.04 too) the client library (libpulse), pactl and pacat (and
# paplay), and
# the libraries all these need that the tree lacks. Kept where Ubuntu has
# them, so that the RUNPATHs they were built with find them.
#
# ARCH=arm64: to the Raspberry Pi's tree, ../build/arm64/root (after
# ARCH=arm64 build.sh), all of it from Ubuntu's arm64 packages
# (../tools/arm64-debs.lock), the same version, the libraries found by
# ../tools/arm64-libs.sh. Its card is the USB speaker.
#
# On the OS (with AUDIO set for os-run.sh):  pulse &   then   paplay FILE.wav
# /bin/desktop starts it when there is a sound card.
set -eu
cd "$(dirname "$0")"
if [ "${ARCH:-x86}" = arm64 ]; then
    root=../build/arm64/root
    triple=aarch64-linux-gnu
    x=../build/arm64/pulse
    ../tools/fetch-arm64-debs.sh
    rm -rf "$x"
    mkdir -p "$x"
    for p in pulseaudio libpulse0 pulseaudio-utils; do cp -a "../build/arm64/debs/$p/." "$x/"; done
    client=$x                                           # libpulse, pactl and pacat
else
    root=../build/root
    triple=x86_64-linux-gnu
    debs=../build/debs
    x=../build/pulse
    mkdir -p "$debs"
    deb=pulseaudio_1%3a16.1+dfsg1-2ubuntu10.1_amd64.deb
    if [ ! -f "$debs/$deb" ]; then
        (cd "$debs" && apt-get download pulseaudio=1:16.1+dfsg1-2ubuntu10.1)
    fi
    printf '%s  %s\n' d26b78e296e1efab12e35a2674b8e698966efd9c194cf840f7b00f8eb64e38c1 "$debs/$deb" | sha256sum -c --quiet -
    rm -rf "$x"
    mkdir -p "$x"
    dpkg-deb -x "$debs/$deb" "$x"
    client=                                             # this machine's
fi

lib=usr/lib/$triple
mods=usr/lib/pulse-16.1+dfsg1/modules
mkdir -p "$root/usr/bin" "$root/$lib/pulseaudio" "$root/$mods"
cp -L "$x/usr/bin/pulseaudio" "$root/usr/bin/"
cp -L "$x/$lib/pulseaudio/libpulsecore-16.1.so" "$root/$lib/pulseaudio/"
for m in module-oss.so liboss-util.so module-native-protocol-unix.so libprotocol-native.so module-null-sink.so \
         module-suspend-on-idle.so; do
    cp -L "$x/$mods/$m" "$root/$mods/"
done
cp -L "$client/$lib/pulseaudio/libpulsecommon-16.1.so" "$root/$lib/pulseaudio/"
cp -L "$client/usr/bin/pactl" "$client/usr/bin/pacat" "$root/usr/bin/"
ln -sf pacat "$root/usr/bin/paplay"                     # pacat plays files as paplay

# Every library these need that the tree doesn't have yet: from this
# machine, or on the Pi from the packages.
if [ "$triple" = aarch64-linux-gnu ]; then
    ../tools/arm64-libs.sh -s "$root" "$root/lib/$triple" "$root/usr/bin/pulseaudio" "$root/usr/bin/pactl" "$root/usr/bin/pacat" "$root/$mods"/*.so \
        "$root/$lib/pulseaudio"/*.so
else
    for f in "$root/usr/bin/pulseaudio" "$root/usr/bin/pactl" "$root/usr/bin/pacat" "$root/$mods"/*.so; do
        LD_LIBRARY_PATH="$root/$lib/pulseaudio:$root/$mods" ldd "$f" | awk '/=> \// { print $1, $3 }'
    done | sort -u | while read -r name path; do
        case "$path" in "$root"/*) continue ;; esac
        [ -e "$root/lib/$triple/$name" ] || cp -L "$path" "$root/lib/$triple/$name"
    done
fi

cat > "$root/bin/pulse" <<'SH'
#!/bin/ash
# PulseAudio, for root's programs (Firefox): playing on the sound card's
# /dev/dsp, through the kernel's OSS, in 4 periods of 4 KiB (85 ms at
# 48 kHz) written as they are played, or on a null sink when there is no
# card. The card is let go (its stream stopped) after 5 s of nothing to
# play. Its socket is /run/user/0/pulse/native, where libpulse looks with
# XDG_RUNTIME_DIR=/run/user/0. Its nice -11 (which the kernel runs
# first); no realtime scheduling (no rtkit), no D-Bus, no exit when idle.
mkdir -p /run/user/0
chmod 700 /run/user/0
export XDG_RUNTIME_DIR=/run/user/0 HOME=/root PATH=/bin:/usr/bin
if [ -e /dev/dsp ]; then
    sink="module-oss device=/dev/dsp record=0 mmap=0 rate=48000 fragments=4 fragment_size=4096 sink_name=card"
else
    sink="module-null-sink sink_name=null"
fi
exec /usr/bin/pulseaudio -n --daemonize=no --exit-idle-time=-1 --realtime=no --high-priority=yes \
    --use-pid-file=no --log-target=stderr -L "$sink" -L "module-native-protocol-unix auth-anonymous=1" \
    -L module-suspend-on-idle "$@"
SH
chmod +x "$root/bin/pulse"
echo "added PulseAudio to $root"
