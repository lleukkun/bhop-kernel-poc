#!/usr/bin/env python3
"""Boot the OS kernel with the file tree in build/root, type some commands
into its shell over the serial port, and save the screen as
build/os-screen.png. The commands are the arguments, or a short tour that
ends with fbbunny, the bunny on /dev/fb0, caught mid-hop as
build/os-fb.png. A command `shot:SECONDS:NAME` waits that long, without
waiting for the prompt, and saves the screen as build/NAME.png."""
import os
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zlib

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.join(here, 'build', 'root')
commands = sys.argv[1:] or ['ls -l /bin', 'cd /lib', 'ls', 'cd /', 'hello "from the screen"',
                            'crash', 'bhello', 'fbbunny 5', 'shot:3:os-fb']
PROMPT = b'$ '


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
    files = sorted(os.path.relpath(os.path.join(d, f), root)
                   for d, _, fs in os.walk(root) for f in fs)
    modules = ','.join(f'{os.path.join(root, f)} /{f}' for f in files)
    qemu = subprocess.Popen([
        'qemu-system-x86_64', '-accel', 'kvm', '-accel', 'tcg', '-cpu', 'max', '-m', '512',
        '-kernel', os.path.join(here, 'build', 'os.bin'), '-initrd', modules,
        '-display', 'none', '-no-reboot',
        '-chardev', f'socket,id=ser,path={serial_path},server=on,wait=off', '-serial', 'chardev:ser',
        '-monitor', f'unix:{monitor_path},server=on,wait=off'])
    try:
        serial = connect(serial_path)
        monitor = connect(monitor_path)
        rest = read_until(serial, PROMPT)
        mon = read_until(monitor, b'(qemu) ')
        shots = {}

        def shot(name):
            path = os.path.join(tmp, name + '.ppm')
            monitor.sendall(f'screendump {path}\n'.encode())
            read_until(monitor, b'(qemu) ')
            shots[name] = open(path, 'rb').read()

        waiting = False
        for c in commands:
            if c.startswith('shot:'):
                _, seconds, name = c.split(':', 2)
                time.sleep(float(seconds))
                shot(name)
                continue
            if waiting:
                rest = read_until(serial, PROMPT, rest)
            serial.sendall(c.encode() + b'\r')
            waiting = True
        if waiting:
            rest = read_until(serial, PROMPT, rest)
        time.sleep(0.2)
        shot('os-screen')
        monitor.sendall(b'quit\n')
        qemu.wait(timeout=10)
    finally:
        if qemu.poll() is None:
            qemu.kill()



def chunk(t, d):
    return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))


for name, data in shots.items():
    parts = data.split(b'\n', 3)
    w, h = map(int, parts[1].split())
    pixels = parts[3]
    raw = b''.join(b'\x00' + pixels[y * w * 3:(y + 1) * w * 3] for y in range(h))
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) \
        + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
    open(os.path.join(here, 'build', name + '.png'), 'wb').write(png)
    print(f'build/{name}.png ({w}x{h})')
