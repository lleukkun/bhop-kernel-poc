#!/usr/bin/env python3
"""Boot the kernel without the exit device, so it halts, and save the VGA
screen as build/screen.png through QEMU's monitor."""
import os, socket, subprocess, time, zlib, struct

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # the top of the tree
sock_path = os.path.join(here, 'build', 'monitor.sock')
ppm = os.path.join(here, 'build', 'screen.ppm')
if os.path.exists(sock_path):
    os.unlink(sock_path)
qemu = subprocess.Popen(['qemu-system-x86_64', '-accel', 'kvm', '-accel', 'tcg', '-cpu', 'max', '-kernel', os.path.join(here, 'build', os.environ.get('KERNEL', 'kernel') + '.bin'),
                         '-display', 'none', '-serial', 'null', '-no-reboot',
                         '-monitor', f'unix:{sock_path},server,nowait'])
try:
    for _ in range(50):
        if os.path.exists(sock_path):
            break
        time.sleep(0.1)
    time.sleep(2)
    s = socket.socket(socket.AF_UNIX)
    s.connect(sock_path)
    def until_prompt():
        buf = b''
        while not buf.endswith(b'(qemu) '):
            part = s.recv(4096)
            if not part:
                break
            buf += part
    until_prompt()
    s.sendall(f'screendump {ppm}\n'.encode())
    until_prompt()
    s.sendall(b'quit\n')
    qemu.wait(timeout=10)
    s.close()
finally:
    if qemu.poll() is None:
        qemu.kill()

data = open(ppm, 'rb').read()
parts = data.split(b'\n', 3)
w, h = map(int, parts[1].split())
pixels = parts[3]
raw = b''.join(b'\x00' + pixels[y * w * 3:(y + 1) * w * 3] for y in range(h))
def chunk(t, d):
    return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) \
    + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
open(os.path.join(here, 'build', 'screen.png'), 'wb').write(png)
print(f'build/screen.png ({w}x{h})')
