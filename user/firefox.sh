#!/bin/sh
# Firefox, on a disk image of its own (../build/firefox.img, ext2, too big
# for the boot modules): Mozilla's tarball, pinned and checked, fetched once
# into ../build/debs, with every library it needs that the boot tree lacks
# (GTK 3 and the rest) copied from this machine, which must be Ubuntu 24.04
# like the tree's, and what GTK reads at run time: compiled GSettings
# schemas, the Adwaita cursors and icons' index, gdk-pixbuf's loaders and
# the MIME database.
# Run after build.sh and weston.sh.
#
# ARCH=arm64: for the Raspberry Pi, ../build/arm64/firefox.img, an SD
# card's image (its size a power of two, as QEMU wants): Mozilla's
# aarch64 tarball, and the libraries from Ubuntu's arm64 packages
# (../tools/arm64-debs.lock), found by ../tools/arm64-libs.sh; no
# gdk-pixbuf loaders past its own (PNG and the rest are built in).
#
# On the OS (DISK=build/firefox.img MEM=3G ./os-run.sh):
#   mount -t ext2 -o ro /dev/hda /mnt
#   /mnt/run-firefox --headless --screenshot /tmp/shot.png file:///mnt/test.html
# On the Pi, the disk is the SD card: mount -t ext2 -o ro /dev/mmcblk0 /mnt
set -eu
cd "$(dirname "$0")"
VERSION=161.0
# SHA-256s from Mozilla's SHA256SUMS for the release, checked against
# SHA256SUMS.asc, signed by Mozilla's release key
# (14F26682D0916CDD81E37B6D61B7B526D98F0353).
if [ "${ARCH:-x86}" = arm64 ]; then
    SHA256=b3c2992292efc4a2f7ab6abe2de0ba6e15a482d41813e469c255a2528cacf10a
    platform=linux-aarch64
    root=../build/arm64/root
    debs=../build/arm64/debs
    tree=../build/arm64/firefox-tree
    img=../build/arm64/firefox.img
    ../tools/fetch-arm64-debs.sh
else
    SHA256=3e9b1e5132d7b53b1ad968c7300281e90e6a0ef57d0656b1516202d686d25733
    platform=linux-x86_64
    root=../build/root
    debs=../build/debs
    tree=../build/firefox-tree
    img=../build/firefox.img
fi
tarball=$debs/firefox-$VERSION.tar.xz
mkdir -p "$debs"
if [ ! -f "$tarball" ]; then
    curl -fsSL -o "$tarball.part" "https://ftp.mozilla.org/pub/firefox/releases/$VERSION/$platform/en-US/firefox-$VERSION.tar.xz"
    mv "$tarball.part" "$tarball"
fi
printf '%s  %s\n' "$SHA256" "$tarball" | sha256sum -c --quiet -
rm -rf "$tree"
mkdir -p "$tree/lib"
tar -C "$tree" -xJf "$tarball"
ff=$(cd "$tree/firefox" && pwd)

# The libraries: what every shared object and program of Firefox's needs,
# found as the loader would with Firefox's own directory first; those
# neither there nor in the boot tree go to /lib on the disk. GTK's
# printing and input-method modules are left out: nothing loads them
# unless asked.
lib=/usr/lib/x86_64-linux-gnu
if [ "$platform" = linux-aarch64 ]; then
    ../tools/arm64-libs.sh -s "$root" -s "$ff" "$tree/lib" "$ff"/*.so "$ff"/firefox-bin "$ff"/gfxtest
else
    for f in "$ff"/*.so "$ff"/firefox-bin "$ff"/gfxtest "$lib"/gdk-pixbuf-2.0/2.10.0/loaders/*.so; do
        [ -e "$f" ] || continue
        LD_LIBRARY_PATH="$ff" ldd "$f" 2>/dev/null | awk '/=> \// { print $1, $3 }'
    done | sort -u | while read -r name path; do
        case "$path" in "$ff"/*) continue ;; esac
        [ -e "$root/lib/x86_64-linux-gnu/$name" ] || cp -L "$path" "$tree/lib/$name"
    done
fi
# gdk-pixbuf's loaders, and its cache of them pointing where they are on the disk.
if [ "$platform" = linux-x86_64 ] && [ -d "$lib/gdk-pixbuf-2.0/2.10.0/loaders" ]; then
    mkdir -p "$tree/gdk-pixbuf/loaders"
    cp -L "$lib"/gdk-pixbuf-2.0/2.10.0/loaders/*.so "$tree/gdk-pixbuf/loaders/"
    sed "s|$lib/gdk-pixbuf-2.0/2.10.0/loaders|/mnt/gdk-pixbuf/loaders|" \
        "$lib/gdk-pixbuf-2.0/2.10.0/loaders.cache" > "$tree/gdk-pixbuf/loaders.cache"
fi
# GSettings: the schemas GTK and Firefox read, compiled.
mkdir -p "$tree/share/glib-2.0/schemas"
cp /usr/share/glib-2.0/schemas/org.gtk.Settings.*.gschema.xml /usr/share/glib-2.0/schemas/org.gnome.desktop.interface.gschema.xml \
    /usr/share/glib-2.0/schemas/org.gnome.desktop.enums.xml "$tree/share/glib-2.0/schemas/" 2>/dev/null || true
cp /usr/share/glib-2.0/schemas/*.gschema.xml "$tree/share/glib-2.0/schemas/" 2>/dev/null || true
cp /usr/share/glib-2.0/schemas/*.enums.xml "$tree/share/glib-2.0/schemas/" 2>/dev/null || true
glib-compile-schemas "$tree/share/glib-2.0/schemas"
find "$tree/share/glib-2.0/schemas" -name '*.xml' -delete
# Cursors and the icon theme's index (GTK draws its own icons from its resources).
mkdir -p "$tree/share/icons"
for t in Adwaita hicolor; do
    if [ -d "/usr/share/icons/$t" ]; then
        mkdir -p "$tree/share/icons/$t"
        cp "/usr/share/icons/$t/index.theme" "$tree/share/icons/$t/"
        [ -d "/usr/share/icons/$t/cursors" ] && cp -a "/usr/share/icons/$t/cursors" "$tree/share/icons/$t/"
    fi
done
# The MIME database, its compiled files only: GIO's guess at what a file
# is, which gdk-pixbuf asks before it picks a loader (GTK's icons fail to
# load, and GTK aborts, without it).
mkdir -p "$tree/share/mime"
find /usr/share/mime -maxdepth 1 -type f -exec cp {} "$tree/share/mime/" \;
# A page to look at, and the launcher.
cat > "$tree/test.html" <<'HTML'
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>BunnyHopper OS</title>
<style>
body { font-family: sans-serif; background: linear-gradient(#1b1440, #6a2c91); color: #fff; margin: 0; padding: 40px; }
h1 { font-size: 64px; color: #7cf06a; text-shadow: 4px 4px #000; margin: 0 0 20px; }
.box { background: rgba(0,0,0,.35); border-radius: 12px; padding: 20px; font-size: 22px; }
</style></head>
<body><h1>BUNNYHOPPER</h1>
<div class="box">Firefox, on a kernel written in BunnyHopper.<br>
<span id="js">JavaScript is not running.</span></div>
<script>document.getElementById("js").textContent = "JavaScript runs: 6 * 7 = " + (6 * 7) + ".";</script>
</body></html>
HTML
# Preferences, copied into the profile at each start: no first-run pages
# or dialogs, no telemetry, updates or studies, and as few processes as
# Firefox will run with (one for web content, none started ahead, none
# for the network), each a copy of libxul's writable pages and heap.
cat > "$tree/user.js" <<'JS'
user_pref("browser.aboutwelcome.enabled", false);
user_pref("browser.preonboarding.enabled", false);
user_pref("termsofuse.bypassNotification", true);
user_pref("datareporting.policy.dataSubmissionPolicyBypassNotification", true);
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("datareporting.healthreport.uploadEnabled", false);
user_pref("toolkit.telemetry.enabled", false);
user_pref("browser.startup.homepage_override.mstone", "ignore");
user_pref("startup.homepage_welcome_url", "");
user_pref("startup.homepage_welcome_url.additional", "");
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("app.update.auto", false);
user_pref("app.normandy.enabled", false);
user_pref("extensions.update.enabled", false);
user_pref("dom.ipc.processCount", 1);
user_pref("dom.ipc.processCount.webIsolated", 1);
user_pref("fission.autostart", false);
user_pref("dom.ipc.processPrelaunch.enabled", false);
user_pref("network.process.enabled", false);
user_pref("network.manage-offline-status", false);
user_pref("network.trr.mode", 5);
user_pref("network.captive-portal-service.enabled", false);
user_pref("network.connectivity-service.enabled", false);
user_pref("network.dns.disablePrefetch", true);
user_pref("network.prefetch-next", false);
user_pref("dom.security.https_first", false);
user_pref("browser.safebrowsing.malware.enabled", false);
user_pref("browser.safebrowsing.phishing.enabled", false);
user_pref("browser.safebrowsing.downloads.enabled", false);
user_pref("browser.safebrowsing.update.enabled", false);
user_pref("dom.push.connection.enabled", false);
user_pref("extensions.getAddons.cache.enabled", false);
user_pref("browser.region.update.enabled", false);
user_pref("browser.region.network.url", "");
user_pref("media.gmp-manager.url", "");
user_pref("media.gmp-provider.enabled", false);
user_pref("browser.topsites.contile.enabled", false);
user_pref("browser.newtabpage.activity-stream.feeds.topsites", false);
user_pref("services.settings.server", "http://127.0.0.1:1/");
user_pref("geo.enabled", false);
JS
cat > "$tree/run-firefox" <<'SH'
#!/bin/ash
# Firefox from the disk mounted on /mnt, for the compositor on wayland-0
# (or --headless), with what it would want of a desktop switched off: its
# sandbox (seccomp and namespaces), the crash reporter, and updates.
d=/mnt
export LD_LIBRARY_PATH=$d/lib:$d/firefox
export XDG_RUNTIME_DIR=/run/user/0 WAYLAND_DISPLAY=wayland-0 HOME=/tmp/ff-home
export XDG_DATA_DIRS=$d/share GSETTINGS_SCHEMA_DIR=$d/share/glib-2.0/schemas
export GDK_PIXBUF_MODULE_FILE=$d/gdk-pixbuf/loaders.cache XCURSOR_PATH=$d/share/icons
export GDK_BACKEND=wayland MOZ_ENABLE_WAYLAND=1 NO_AT_BRIDGE=1 GTK_A11Y=none
export MOZ_DISABLE_CONTENT_SANDBOX=1 MOZ_DISABLE_GMP_SANDBOX=1 MOZ_DISABLE_RDD_SANDBOX=1
export MOZ_DISABLE_SOCKET_PROCESS_SANDBOX=1 MOZ_DISABLE_UTILITY_SANDBOX=1 MOZ_DISABLE_GPU_SANDBOX=1
export MOZ_CRASHREPORTER_DISABLE=1 MOZ_DISABLE_AUTO_SAFE_MODE=1
mkdir -p "$HOME" /tmp/ff-profile
cp $d/user.js /tmp/ff-profile/user.js
# Sound through PulseAudio (/bin/pulse), when it runs. Else no sound
# device at all: Firefox then plays media on the system clock, where it
# would wait for an audio stream that never starts, and a video with sound
# would stop.
if [ ! -S /run/user/0/pulse/native ]; then
    echo 'user_pref("media.cubeb.force_null_context", true);' >> /tmp/ff-profile/user.js
fi
# More preferences, from a file FF_PREFS names (the tests').
if [ -n "${FF_PREFS:-}" ]; then cat "$FF_PREFS" >> /tmp/ff-profile/user.js; fi
exec "$d/firefox/firefox-bin" --no-remote --profile /tmp/ff-profile "$@"
SH
chmod +x "$tree/run-firefox"
# Its icon at the panel's size, for /bin/desktop's launcher.
python3 ../tools/pngscale.py "$tree/firefox/browser/chrome/icons/default/default32.png" 24 "$tree/firefox-24.png"
size=$(du -sm "$tree" | cut -f1)
rm -f "$img"
mkfs.ext2 -q -F -b 4096 -L firefox -d "$tree" "$img" "$((size + size / 4 + 64))M"
if [ "$platform" = linux-aarch64 ]; then              # an SD card: a power of two
    have=$(stat -c %s "$img")
    card=1048576
    while [ "$card" -lt "$have" ]; do card=$((card * 2)); done
    truncate -s "$card" "$img"
fi
echo "built $img ($(du -sm "$img" | cut -f1) MiB, $(find "$tree/lib" -type f | wc -l) libraries)"
