#!/usr/bin/env python3
"""Boot the OS kernel with the file tree in build/root, type some commands
into its shell over the serial port, and save the screen as
build/os-screen.png. The commands are the arguments, or a short tour that
ends with fbbunny, the bunny on /dev/fb0, caught mid-hop as
build/os-fb.png. A command `shot:SECONDS:NAME` waits that long, without
waiting for the prompt, and saves the screen as build/NAME.png; one
`raw:TEXT` types TEXT and Enter without waiting for bsh's prompt (for
zsh, say), then waits a second and a half; \\xNN in TEXT is that byte
(\\x1a is Ctrl-Z), and a TEXT that ends in a control character gets no
Enter. `mon:COMMAND` gives QEMU's monitor COMMAND (sendkey a,
mouse_move 10 5, mouse_button 1: input as a keyboard and a mouse would
give it). What came over the serial port is saved as build/os-serial.txt."""
import os
import re
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import zlib

here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # the top of the tree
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


class Drain:
    """Reads the serial port all along, so that the kernel never waits to
    write to it (it would, with interrupts off, once QEMU's buffer is
    full); prompt() waits for the next PROMPT in what came."""

    def __init__(self, s):
        self.s, self.buf, self.at, self.cond = s, b'', 0, threading.Condition()
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        while part := self.s.recv(4096):
            with self.cond:
                self.buf += part
                self.cond.notify_all()

    def prompt(self):
        with self.cond:
            while (i := self.buf.find(PROMPT, self.at)) < 0:
                if not self.cond.wait(timeout=60):
                    raise SystemExit('no prompt')
            self.at = i + len(PROMPT)


with tempfile.TemporaryDirectory() as tmp:
    serial_path = os.path.join(tmp, 'serial.sock')
    monitor_path = os.path.join(tmp, 'monitor.sock')
    files, links = [], {}
    for d, _, fs in os.walk(root):
        for f in fs:
            path = os.path.join(d, f)
            if os.path.islink(path):        # one more path of its target's module
                target = os.path.relpath(os.path.realpath(path), root)
                links.setdefault(target, []).append('/' + os.path.relpath(path, root))
            else:
                files.append(os.path.relpath(path, root))
    modules = ','.join(' '.join([os.path.join(root, f), '/' + f] + sorted(links.get(f, [])))
                       for f in sorted(files))
    qemu = subprocess.Popen([
        'qemu-system-x86_64', '-accel', 'kvm', '-accel', 'tcg', '-cpu', 'max', '-m', '512',
        '-kernel', os.path.join(here, 'build', 'os.bin'), '-initrd', modules,
        '-display', 'none', '-no-reboot', '-nic', 'none',
        '-chardev', f'socket,id=ser,path={serial_path},server=on,wait=off', '-serial', 'chardev:ser',
        '-monitor', f'unix:{monitor_path},server=on,wait=off'])
    try:
        serial = connect(serial_path)
        monitor = connect(monitor_path)
        drain = Drain(serial)
        drain.prompt()
        mon = read_until(monitor, b'(qemu) ')
        shots = {}

        def shot(name):
            path = os.path.join(tmp, name + '.ppm')
            monitor.sendall(f'screendump {path}\n'.encode())
            read_until(monitor, b'(qemu) ')
            shots[name] = open(path, 'rb').read()

        waiting = False
        for c in commands:
            if c.startswith('raw:'):
                if waiting:
                    drain.prompt()
                    waiting = False
                text = re.sub(rb'\\x([0-9a-fA-F]{2})', lambda m: bytes([int(m[1], 16)]), c[4:].encode())
                serial.sendall(text if text[-1:] < b' ' else text + b'\r')   # \x1a, say: as it is
                time.sleep(1.5)
                continue
            if c.startswith('mon:'):                # a QEMU monitor command: sendkey a, mouse_move 5 5
                monitor.sendall(c[4:].encode() + b'\n')
                read_until(monitor, b'(qemu) ')
                time.sleep(0.3)
                continue
            if c.startswith('shot:'):
                _, seconds, name = c.split(':', 2)
                time.sleep(float(seconds))
                shot(name)
                continue
            if waiting:
                drain.prompt()
            serial.sendall(c.encode() + b'\r')
            waiting = True
        if waiting:
            drain.prompt()
        time.sleep(0.2)
        shot('os-screen')
        with drain.cond:
            open(os.path.join(here, 'build', 'os-serial.txt'), 'wb').write(drain.buf)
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
