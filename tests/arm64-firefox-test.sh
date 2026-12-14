#!/bin/sh
# Firefox on the Raspberry Pi's OS kernel (ARCH=arm64 user/firefox.sh: its
# disk, the SD card here), as tests/os-sound-test.sh has it on the PC:
# headless, an 8 s video with sound (440 Hz) from a server on the host
# (10.0.2.2, through the USB Ethernet adapter), played to its end, muted;
# then its sound on its own, played through PulseAudio on the USB speaker,
# recorded all there and in one piece. (Played with the video, the sound
# comes in pieces: QEMU emulates the Pi's CPU, and Firefox drawing the
# frames takes all of it.) Then on the screen: a page whose JavaScript tells the server it
# ran, full screen (--kiosk) in Weston's desktop shell, and a screenshot
# of it (build/arm64/firefox-weston.ppm; the sound, firefox.wav). (In Weston's kiosk shell
# Firefox draws but isn't shown, on the PC too.) The video is smaller than
# the PC's test's, 160x120 at 10 frames a second. With 8 GiB
# (MEM). Skipped without the disk, Weston and PulseAudio in the tree, or
# ffmpeg.
set -u
cd "$(dirname "$0")/.."
if [ ! -f build/arm64/firefox.img ] || [ ! -x build/arm64/root/usr/bin/weston ] \
    || [ ! -x build/arm64/root/usr/bin/pulseaudio ] || ! command -v ffmpeg > /dev/null; then
    echo "skip  arm64 firefox: needs build/arm64/firefox.img, Weston and PulseAudio in the tree, and ffmpeg"
    exit 0
fi
qemu=${QEMU_AARCH64:-build/qemu/bin/qemu-system-aarch64}
mem=${MEM:-8G}
work=$(mktemp -d)
server=
qemu_pid=
trap 'if [ -n "$server" ]; then kill "$server"; fi; if [ -n "$qemu_pid" ]; then kill "$qemu_pid" 2>/dev/null; fi; rm -rf "$work"' EXIT
status=0
trap '' PIPE                    # QEMU gone early: its output says why, below
mkdir "$work/www"
ffmpeg -loglevel error -f lavfi -i testsrc=size=160x120:rate=10 -f lavfi -i sine=frequency=440:sample_rate=48000 \
    -t 8 -c:v libvpx -b:v 100k -c:a libopus -b:a 64k "$work/www/tone.webm"
ffmpeg -loglevel error -f lavfi -i sine=frequency=440:sample_rate=48000 -t 8 -c:a libopus -b:a 64k "$work/www/tone.opus.webm"
cat > "$work/www/video.html" <<'HTML'
<!DOCTYPE html>
<title>sound</title>
<video id="v" src="tone.webm" autoplay muted></video>
<audio id="a" src="tone.opus.webm"></audio>
<script>
const v = document.getElementById('v'), a = document.getElementById('a');
const report = s => fetch('/report', {method: 'POST', body: s});
for (const e of ['playing', 'ended', 'error'])
  v.addEventListener(e, () => report(e + ' ' + v.currentTime.toFixed(1)));
for (const e of ['playing', 'ended', 'error'])
  a.addEventListener(e, () => report('sound ' + e + ' ' + a.currentTime.toFixed(1)));
v.addEventListener('ended', () => a.play());
</script>
HTML
cat > "$work/www/page.html" <<'HTML'
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>BunnyHopper on a Pi</title>
<style>
body { font-family: sans-serif; background: #6a2c91; color: #fff; margin: 0; padding: 40px; }
h1 { font-size: 64px; color: #7cf06a; margin: 0 0 20px; }
</style></head>
<body><h1>BUNNYHOPPER</h1><p>Firefox on a Raspberry Pi, on a kernel written in BunnyHopper.</p>
<script>fetch('/report', {method: 'POST', body: 'page ' + (6 * 7)});</script>
</body></html>
HTML
cat > "$work/server.py" <<'PY'
import http.server, os, sys
os.chdir(sys.argv[1])
log = open(sys.argv[2], 'a', buffering=1)
class H(http.server.SimpleHTTPRequestHandler):
    def do_POST(self):
        log.write(self.rfile.read(int(self.headers.get('Content-Length', 0))).decode() + '\n')
        self.send_response(204); self.end_headers()
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
open(sys.argv[3], 'w').write(str(s.server_address[1]))
s.serve_forever()
PY
: > "$work/reports"
python3 -I "$work/server.py" "$work/www" "$work/reports" "$work/port" &
server=$!
n=0
while [ ! -s "$work/port" ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
port=$(cat "$work/port")
mkfifo "$work/in" "$work/mon.in" "$work/mon.out"
timeout 900 "$qemu" -M raspi4b -m "$mem" -kernel build/arm64/os.elf -serial stdio -display none \
    -semihosting -no-reboot -drive if=sd,format=raw,file=build/arm64/firefox.img,snapshot=on \
    -netdev user,id=n0 -device usb-net,netdev=n0 -device usb-kbd -device usb-mouse \
    -audiodev wav,id=a0,path="$work/firefox.wav",out.frequency=48000 -device usb-audio,audiodev=a0 \
    -monitor pipe:"$work/mon" < "$work/in" > "$work/raw" 2>&1 &
qemu_pid=$!
cat "$work/mon.out" > "$work/mon.log" &
exec 3> "$work/in" 4> "$work/mon.in"
until_seen() {                                       # until $1 is in the output $2 times, or $3 s (60)
    waited=0
    until [ "$(grep -c -- "$1" "$work/raw")" -ge "$2" ] || [ $waited -ge $((2 * ${3:-60})) ]; do
        sleep 0.5; waited=$((waited + 1))
    done
}
reported() {                                         # until the page reports $1, or $2 s
    waited=0
    until grep -qs "^$1" "$work/reports" || [ $waited -ge "$2" ]; do sleep 1; waited=$((waited + 1)); done
}
until_seen '~ #' 1
until_seen 'net: 10.0.2.15' 1
printf '%s\n' 'mount -t ext2 -o ro /dev/mmcblk0 /mnt; pulse > /tmp/pulse.log 2>&1 &' >&3
printf '%s\n' "printf 'user_pref(\"media.autoplay.default\", 0);\\nuser_pref(\"media.autoplay.blocking_policy\", 0);\\n' > /tmp/prefs.js" >&3
printf '%s\n' 'n=0; until [ -S /run/user/0/pulse/native ] || [ $n -ge 200 ]; do sleep 0.1; n=$((n + 1)); done; echo PULSE-UP' >&3
until_seen PULSE-UP 2
printf '%s\n' "FF_PREFS=/tmp/prefs.js /mnt/run-firefox --headless http://10.0.2.2:$port/video.html > /tmp/ff.log 2>&1 &" >&3
reported 'sound ended' 500
sleep 2
printf '%s\n' 'kill %2; wait %2; echo HEADLESS-DONE' >&3
until_seen HEADLESS-DONE 2

# On the screen.
printf '%s\n' 'weston-desktop --idle-time=0 --log=/tmp/weston.log &' >&3   # no blanking: Firefox can take minutes
printf '%s\n' 'n=0; until [ -S /run/user/0/wayland-0 ] || [ $n -ge 300 ]; do sleep 0.1; n=$((n + 1)); done; echo DRM-UP' >&3
until_seen DRM-UP 2
printf '%s\n' "/mnt/run-firefox --kiosk http://10.0.2.2:$port/page.html > /tmp/ff2.log 2>&1 &" >&3
reported page 400
sleep 20                                             # drawn by then
printf 'screendump %s\n' "$work/screen.ppm" >&4
n=0
while [ ! -s "$work/screen.ppm" ] && [ $n -lt 40 ]; do sleep 0.5; n=$((n + 1)); done
sleep 1
cp "$work/screen.ppm" build/arm64/firefox-weston.ppm 2>/dev/null
cp "$work/firefox.wav" build/arm64/firefox.wav 2>/dev/null
printf '%s\n' 'tail -5 /tmp/ff.log /tmp/ff2.log; exit' >&3
sleep 3
printf 'halt\n' >&3
exec 3>&- 4>&-
wait $qemu_pid
qemu_pid=
tr -d '\r' < "$work/raw" > "$work/out"

if grep -qs '^playing' "$work/reports" && grep -qs '^ended 8.0' "$work/reports"; then
    echo "ok    arm64 firefox: played the video to its end, muted"
else
    echo "FAIL  arm64 firefox: played the video to its end, muted: $(tr '\n' ' ' < "$work/reports")"; status=1
fi
if grep -qs '^sound playing' "$work/reports" && grep -qs '^sound ended 8.0' "$work/reports"; then
    echo "ok    arm64 firefox: then the sound to its end"
else
    echo "FAIL  arm64 firefox: then the sound to its end: $(tr '\n' ' ' < "$work/reports")"; status=1
fi
# The sound: split where it is quiet for 10 ms, its length and pitch, and
# whether its largest step between samples is a clean sine's, after its
# first 50 ms (Firefox's hole at its start, as on the PC). QEMU's WAV file
# has its sizes set here if it left them 0.
python3 -I - "$work/firefox.wav" > "$work/sounds" <<'PY'
import io, math, struct, sys, wave
d = bytearray(open(sys.argv[1], "rb").read())
d[4:8] = struct.pack("<I", len(d) - 8)
d[40:44] = struct.pack("<I", len(d) - 44)
w = wave.open(io.BytesIO(bytes(d)))
rate, ch, n = w.getframerate(), w.getnchannels(), w.getnframes()
left = struct.unpack(f"<{n * ch}h", w.readframes(n))[0::ch]
sounds, start, quiet = [], None, 0
for i, v in enumerate(left):
    if abs(v) > 200:
        if start is None: start = i
        quiet = 0
    elif start is not None:
        quiet += 1
        if quiet > rate // 100:
            sounds.append((start, i - quiet)); start = None
if start is not None: sounds.append((start, n - 1 - quiet))
for a, b in sounds:
    seg = left[a:b + 1]
    if len(seg) < 2:
        print("click"); continue
    hz = sum(1 for i in range(1, len(seg)) if seg[i - 1] < 0 <= seg[i]) * rate / len(seg)
    peak = max(abs(v) for v in seg)
    first = max(1, min(len(seg) - 1, int(0.05 * rate)))
    step = max(abs(seg[i] - seg[i - 1]) for i in range(first, len(seg)))
    clean = step <= 1.15 * 2 * math.pi * hz * peak / rate + 50
    print(f"{len(seg) / rate:.2f} s, {round(hz / 10) * 10} Hz, {'clean' if clean else 'clicks'}")
PY
case "$(cat "$work/sounds")" in
    "8.00 s, 440 Hz, clean" | "8.01 s, 440 Hz, clean") echo "ok    arm64 firefox: and its sound, 8 s in one piece" ;;
    *) echo "FAIL  arm64 firefox: and its sound, 8 s in one piece: $(tr '\n' ';' < "$work/sounds")"; status=1 ;;
esac
if grep -qs '^page 42$' "$work/reports"; then
    echo "ok    arm64 firefox: in Weston, a page's JavaScript ran"
else
    echo "FAIL  arm64 firefox: in Weston, a page's JavaScript ran"; status=1
fi
# The screenshot: the page's purple over most of the screen.
share=$(python3 -I - "$work/screen.ppm" 2>/dev/null <<'PY'
import sys
data = open(sys.argv[1], 'rb').read()
fields, at = [], 0
while len(fields) < 4:
    while data[at:at + 1].isspace(): at += 1
    end = at
    while not data[end:end + 1].isspace(): end += 1
    fields.append(data[at:end]); at = end
at += 1
w, h = int(fields[1]), int(fields[2])
px = data[at:]
n = hit = 0
for y in range(0, h, 4):
    for x in range(0, w, 4):
        r, g, b = px[3 * (y * w + x):3 * (y * w + x) + 3]
        n += 1
        hit += abs(r - 0x6a) < 8 and abs(g - 0x2c) < 8 and abs(b - 0x91) < 8
print(100 * hit // n)
PY
)
if [ "${share:-0}" -ge 50 ]; then
    echo "ok    arm64 firefox: the page on the screen ($share% of it its purple)"
else
    echo "FAIL  arm64 firefox: the page on the screen (${share:-no screenshot}% purple)"; status=1
fi
if [ $status -ne 0 ]; then tail -30 "$work/out"; fi
exit $status
