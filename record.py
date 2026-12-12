#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.10"
# dependencies = ["pillow==10.4.0"]
# ///
"""Record one loop of build/$KERNEL.elf (default bunny) as a looping GIF,
build/$KERNEL.gif.

The kernel is booted with `record` on its command line. It announces
"record <frames> <delay ms>" on the serial port, then for each frame prints
"frame <n>" once the frame is on the screen and waits for a byte; meanwhile
this takes a screendump through QEMU's monitor. Every frame is captured
exactly, and the last one leads back into the first."""
import os
import socket
import subprocess
import tempfile
import time

from PIL import Image

here = os.path.dirname(os.path.abspath(__file__))
kernel = os.environ.get('KERNEL', 'bunny')


class Lines:
    """A socket read as lines."""

    def __init__(self, sock):
        self.sock, self.buf = sock, b''

    def __iter__(self):
        while True:
            while b'\n' not in self.buf:
                part = self.sock.recv(4096)
                if not part:
                    return
                self.buf += part
            line, self.buf = self.buf.split(b'\n', 1)
            yield line.decode(errors='replace').strip()


def connect(path):
    s = socket.socket(socket.AF_UNIX)
    for _ in range(100):
        try:
            s.connect(path)
            return s
        except (FileNotFoundError, ConnectionRefusedError):
            time.sleep(0.1)
    raise SystemExit(f'no socket at {path}')


with tempfile.TemporaryDirectory() as tmp:
    serial_path = os.path.join(tmp, 'serial.sock')
    monitor_path = os.path.join(tmp, 'monitor.sock')
    qemu = subprocess.Popen([
        'qemu-system-x86_64', '-accel', 'kvm', '-accel', 'tcg', '-cpu', 'max',
        '-kernel', os.path.join(here, 'build', kernel + '.elf'), '-append', 'record',
        '-display', 'none', '-no-reboot',
        '-chardev', f'socket,id=ser,path={serial_path},server=on,wait=off', '-serial', 'chardev:ser',
        '-monitor', f'unix:{monitor_path},server=on,wait=off'])
    frames, delay = [], 100
    try:
        serial = connect(serial_path)
        monitor = connect(monitor_path)

        def until_prompt():
            buf = b''
            while not buf.endswith(b'(qemu) '):
                part = monitor.recv(4096)
                if not part:
                    break
                buf += part

        until_prompt()
        for line in Lines(serial):
            words = line.split()
            if words[:1] == ['record']:
                delay = int(words[2])
            elif words[:1] == ['frame']:
                ppm = os.path.join(tmp, f'{int(words[1]):04}.ppm')
                monitor.sendall(f'screendump {ppm}\n'.encode())
                until_prompt()
                frames.append(ppm)
                serial.sendall(b'n')
            elif line == 'bye':
                break
        monitor.sendall(b'quit\n')
        qemu.wait(timeout=10)
    finally:
        if qemu.poll() is None:
            qemu.kill()

    images = []
    for ppm in frames:
        with Image.open(ppm) as im:
            im = im.convert('RGB')
            images.append(im.resize((im.width // 2, im.height // 2), Image.NEAREST)
                          .quantize(colors=256, method=Image.Quantize.MEDIANCUT))
    if not images:
        raise SystemExit('no frames: does the kernel support `record`?')
    out = os.path.join(here, 'build', kernel + '.gif')
    images[0].save(out, save_all=True, append_images=images[1:], duration=delay, loop=0)
    print(f'build/{kernel}.gif ({len(images)} frames of {delay} ms, {os.path.getsize(out) // 1024} KiB)')
