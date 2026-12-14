#!/bin/sh
# Boots the OS kernel with a sound card (an Intel HD audio one, AUDIO=wav:
# its sound recorded to a file at 48 kHz) and checks what it played: on
# /dev/dsp, user/tone's sine waves, 440 Hz in stereo for a second and
# 1000 Hz in mono at 44.1 kHz for half of one, then one written with
# pauses, so that the card runs out (it plays silence then, not the sound
# before); through PulseAudio (user/pulse.sh), a second more. Each must be
# there, as long as written, at its pitch, with no clicks (no step between
# samples bigger than the sine's own). Then, if Firefox's disk is built
# (user/firefox.sh) and there is ffmpeg, Firefox plays a video with an
# 8 s sound track of 440 Hz from a server here, to its end: the page says
# so, and the sound is all there, in one piece. (Firefox leaves a hole of
# 7.5 ms in it 13 ms after its start, always the same, before the card:
# what is clean there is judged after its first 50 ms.) Needs build/os.bin
# and build/root (user/build.sh, weston.sh and pulse.sh).
set -u
cd "$(dirname "$0")/.."
work=$(mktemp -d)
server=
trap 'if [ -n "$server" ]; then kill "$server"; fi; rm -rf "$work"' EXIT
status=0
check() {
    if grep -qF -- "$1" "$work/out"; then echo "ok    sound: $1"; else echo "FAIL  sound: $1"; status=1; fi
}
# The sounds in a WAV file, split where it is quiet for 10 ms: a line for
# each, its length, its pitch (from zero crossings) and whether its largest
# step between samples, after its first $2 seconds, is no more than a clean
# sine's (+15%).
sounds() {
    python3 - "$1" "${2:-0}" <<'PY'
import math, struct, sys, wave
w = wave.open(sys.argv[1])
skip = float(sys.argv[2])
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
    first = max(1, min(len(seg) - 1, int(skip * rate)))
    step = max(abs(seg[i] - seg[i - 1]) for i in range(first, len(seg)))
    clean = step <= 1.15 * 2 * math.pi * hz * peak / rate + 50
    print(f"{len(seg) / rate:.2f} s, {round(hz / 10) * 10} Hz, {'clean' if clean else 'clicks'}")
PY
}

{
sleep 3
printf '%s\n' 'tone 440 1' 'tone 1000 0.5 44100 1' 'tone 440 1 48000 2 500'
sleep 6
printf '%s\n' 'pulse > /tmp/pulse.log 2>&1 &'
sleep 3
printf '%s\n' 'tone -r 440 1 | pacat --format=s16le --rate=48000 --channels=2; echo "pacat: $?"'
sleep 3
printf '%s\n' 'exit'
} | AUDIO="wav,path=$work/tones.wav,out.frequency=48000" NIC=none INIT=/bin/zsh timeout 40 ./os-run.sh 2>&1 | tr -d '\r' > "$work/out"
check 'sound: HD audio, codec'
check 'tone: 440 Hz, 1 s, at 48000 Hz, 2 channels; room 16 of 16 fragments of 4096 bytes'
check 'tone: 1000 Hz, 0.5 s, at 44100 Hz, 1 channels'
check 'tone: played'
check 'pacat: 0'
sounds "$work/tones.wav" > "$work/sounds"
expect='1.00 s, 440 Hz, clean
0.50 s, 1000 Hz, clean
0.25 s, 440 Hz, clean
0.25 s, 440 Hz, clean
0.25 s, 440 Hz, clean
0.25 s, 440 Hz, clean
1.00 s, 440 Hz, clean'
if [ "$(cat "$work/sounds")" = "$expect" ]; then
    echo "ok    sound: the card played them all, in one piece each, at their pitch, without clicks"
else
    echo "FAIL  sound: the card played them all, in one piece each, at their pitch, without clicks"
    status=1
    cat "$work/sounds"
fi

# Firefox: a video with sound, from a server here (10.0.2.2 on the OS).
if [ -f build/firefox.img ] && command -v ffmpeg > /dev/null; then
    mkdir "$work/www"
    ffmpeg -loglevel error -f lavfi -i testsrc=size=320x240:rate=25 -f lavfi -i sine=frequency=440:sample_rate=48000 \
        -t 8 -c:v libvpx -b:v 300k -c:a libopus -b:a 64k "$work/www/tone.webm"
    cat > "$work/www/video.html" <<'HTML'
<!DOCTYPE html>
<title>sound</title>
<video id="v" src="tone.webm" autoplay></video>
<script>
const v = document.getElementById('v');
for (const e of ['playing', 'ended', 'error'])
  v.addEventListener(e, () => fetch('/report', {method: 'POST', body: e + ' ' + v.currentTime.toFixed(1)}));
</script>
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
    python3 -I "$work/server.py" "$work/www" "$work/reports" "$work/port" &
    server=$!
    n=0
    while [ ! -s "$work/port" ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
    port=$(cat "$work/port")
    {
    sleep 3
    printf '%s\n' 'pulse > /tmp/pulse.log 2>&1 &' 'mount -t ext2 -o ro /dev/hda /mnt'
    printf '%s\n' "printf 'user_pref(\"media.autoplay.default\", 0);\\nuser_pref(\"media.autoplay.blocking_policy\", 0);\\n' > /tmp/prefs.js"
    sleep 2
    printf '%s\n' "FF_PREFS=/tmp/prefs.js /mnt/run-firefox --headless http://10.0.2.2:$port/video.html > /tmp/ff.log 2>&1 &"
    n=0
    while ! grep -qs '^ended' "$work/reports" && [ $n -lt 60 ]; do sleep 1; n=$((n + 1)); done
    sleep 1
    printf '%s\n' 'exit'
    } | DISK=build/firefox.img AUDIO="wav,path=$work/firefox.wav,out.frequency=48000" MEM=3G INIT=/bin/zsh \
        timeout 100 ./os-run.sh > "$work/ff-out" 2>&1
    if grep -qs '^playing' "$work/reports" && grep -qs '^ended 8.0' "$work/reports"; then
        echo "ok    sound: Firefox played the video to its end"
    else
        echo "FAIL  sound: Firefox played the video to its end"; status=1; cat "$work/reports"
    fi
    sounds "$work/firefox.wav" 0.05 > "$work/ff-sounds"
    if [ "$(cat "$work/ff-sounds")" = "8.00 s, 440 Hz, clean" ] || [ "$(cat "$work/ff-sounds")" = "8.01 s, 440 Hz, clean" ]; then
        echo "ok    sound: and its sound, 8 s in one piece"
    else
        echo "FAIL  sound: and its sound, 8 s in one piece"; status=1; cat "$work/ff-sounds"
    fi
fi
if [ $status -ne 0 ]; then tail -20 "$work/out"; fi
exit $status
