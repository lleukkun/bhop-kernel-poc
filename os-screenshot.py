#!/usr/bin/env python3
"""Boot the OS kernel with the programs in build/user, type some commands
into its console over the serial port, and save the VGA text screen as
build/os-screen.png. The commands are the arguments, or a short tour."""
import os
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib

here = os.path.dirname(os.path.abspath(__file__))
user = os.path.join(here, 'build', 'user')
commands = sys.argv[1:] or ['hello "from the screen"', 'crash', 'bhello', 'mem']


def connect(path):
    s = socket.socket(socket.AF_UNIX)
    for _ in range(100):
        try:
            s.connect(path)
            return s
        except (FileNotFoundError, ConnectionRefusedError):
            time.sleep(0.1)
    raise SystemExit(f'no socket at {path}')


def read_until(s, marker, buf=b''):
    while marker not in buf:
        part = s.recv(4096)
        if not part:
            raise SystemExit(f'connection closed before {marker!r}')
        buf += part
    return buf.split(marker, 1)[1]


with tempfile.TemporaryDirectory() as tmp:
    serial_path = os.path.join(tmp, 'serial.sock')
    monitor_path = os.path.join(tmp, 'monitor.sock')
    ppm = os.path.join(tmp, 'screen.ppm')
    modules = ','.join(os.path.join(user, f) for f in sorted(os.listdir(user)))
    qemu = subprocess.Popen([
        'qemu-system-x86_64', '-accel', 'kvm', '-accel', 'tcg', '-cpu', 'max', '-m', '512',
        '-kernel', os.path.join(here, 'build', 'os.bin'), '-initrd', modules,
        '-display', 'none', '-no-reboot',
        '-chardev', f'socket,id=ser,path={serial_path},server=on,wait=off', '-serial', 'chardev:ser',
        '-monitor', f'unix:{monitor_path},server=on,wait=off'])
    try:
        serial = connect(serial_path)
        monitor = connect(monitor_path)
        rest = read_until(serial, b'bhop$ ')
        for c in commands:
            serial.sendall(c.encode() + b'\r')
            rest = read_until(serial, b'bhop$ ', rest)
        read_until(monitor, b'(qemu) ')
        monitor.sendall(f'screendump {ppm}\n'.encode())
        read_until(monitor, b'(qemu) ')
        monitor.sendall(b'quit\n')
        qemu.wait(timeout=10)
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
open(os.path.join(here, 'build', 'os-screen.png'), 'wb').write(png)
print(f'build/os-screen.png ({w}x{h})')
