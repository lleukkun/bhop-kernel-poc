#!/usr/bin/env python3
"""Boot the OS kernel with keymap=fi and type a command on its PS/2
keyboard, through QEMU's monitor (sendkey, which names keys by their place
on a US keyboard), then check what the shell echoed on the serial console:
AltGr, dead keys, Shift and Caps Lock, Backspace, and characters beyond
ASCII as UTF-8. Prints ok/FAIL lines like os-test.sh; exits 1 on a failure."""
import os
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
KEYS = [
    'e', 'c', 'h', 'o', 'spc',
    'apostrophe', 'semicolon', 'bracket_left', 'spc',          # äöå
    'shift-apostrophe', 'shift-bracket_left', 'spc',           # ÄÅ
    'alt_r-7', 'x', 'alt_r-0', 'spc',                          # {x}
    'alt_r-2', 'alt_r-minus', 'alt_r-bracket_right', 'spc',    # @\~
    'equal', 'e', 'bracket_right', 'u', 'shift-equal', 'a', 'spc',   # dead keys: éüà
    'shift-a', 'caps_lock', 'b', 'shift-c', 'caps_lock', 'd', 'spc', # ABcd
    'x', 'y', 'backspace', 'z', 'ret',
    'e', 'x', 'i', 't', 'ret',
    'h', 'a', 'l', 't', 'ret',
]
WANT = ['/$ echo äöå ÄÅ {x} @\\~ éüà ABcd xy\x08 \x08z', 'äöå ÄÅ {x} @\\~ éüà ABcd xz', 'bye']


def modules():
    root = os.path.join(HERE, 'build/root')
    mods = []
    for d, _, files in sorted(os.walk(root)):
        for f in sorted(files):
            rel = os.path.join(d, f)[len(root):]
            mods.append(f'build/root{rel} {rel}')
    return ','.join(mods)


def main():
    with tempfile.TemporaryDirectory() as tmp:
        sock = os.path.join(tmp, 'monitor')
        serial = os.path.join(tmp, 'serial')
        cmd = ['qemu-system-x86_64', '-accel', 'kvm', '-accel', 'tcg', '-cpu', 'max', '-m', '512',
               '-kernel', 'build/os.bin', '-initrd', modules(), '-append', 'keymap=fi',
               '-serial', 'file:' + serial, '-display', 'none', '-no-reboot',
               '-device', 'isa-debug-exit,iobase=0xf4,iosize=0x04',
               '-monitor', f'unix:{sock},server,nowait']
        q = subprocess.Popen(cmd, cwd=HERE, stdin=subprocess.DEVNULL)
        try:
            deadline = time.time() + 20
            while b'$ ' not in (open(serial, 'rb').read() if os.path.exists(serial) else b''):
                if time.time() > deadline:
                    raise SystemExit('FAIL  no prompt')
                time.sleep(0.1)
            m = socket.socket(socket.AF_UNIX)
            m.connect(sock)
            m.settimeout(1)
            m.recv(65536)
            for k in KEYS:
                m.sendall(f'sendkey {k}\n'.encode())
                m.recv(65536)
                time.sleep(0.03)
            q.wait(timeout=20)
        finally:
            if q.poll() is None:
                q.kill()
                q.wait()
        text = open(serial, 'rb').read().decode('utf-8', 'replace').replace('\r', '')
    status = 0
    for w in WANT:
        if w in text:
            print('ok    keyboard: ' + w.replace('\x08', '^H'))
        else:
            print('FAIL  keyboard: ' + w.replace('\x08', '^H'))
            status = 1
    if status:
        print('--- serial\n' + text)
    return status


if __name__ == '__main__':
    sys.exit(main())
