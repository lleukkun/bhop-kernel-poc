#!/usr/bin/env python3
"""Boot the OS kernel with keymap=fi and type on its PS/2 keyboard,
through QEMU's monitor (sendkey, which names keys by their place on a US
keyboard), then check what came out on the serial console. First a
command to bsh: AltGr, dead keys, Shift and Caps Lock, Backspace, and
characters beyond ASCII as UTF-8. Then zsh, if the tree has it: its line
editor in raw mode, history on the Up arrow (an escape sequence from the
keyboard), Tab completion, and Ctrl-C for the program in the foreground.
Then the first again on a USB keyboard (QEMU's usb-kbd on an xHCI
controller, which takes the keys once it is there).
Prints ok/FAIL lines like os-test.sh; exits 1 on a failure."""
import os
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # the top of the tree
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


def typed(text):
    """The keys for text, on a Finnish keyboard as far as it goes here."""
    names = {' ': 'spc', '-': 'slash', '.': 'dot', '/': 'shift-7'}
    return [names.get(c, c) for c in text]


ZSH_KEYS = (typed('zsh') + ['ret', 'sleep:5'] + typed('echo hi') + ['ret', 'sleep:1']
            + ['up'] + typed(' there') + ['ret', 'sleep:1']
            + typed('unam') + ['tab'] + typed(' -s') + ['ret', 'sleep:1']
            + typed('spin z 50') + ['ret', 'sleep:3', 'ctrl-c', 'sleep:1']
            + typed('echo st ') + ['alt_r-4', 'shift-minus', 'ret', 'sleep:1']                       # $?
            + typed('exit') + ['ret', 'sleep:1'] + typed('exit') + ['ret'] + typed('halt') + ['ret'])
ZSH_WANT = ['hi there', 'BunnyHopper\n', '^C', 'st 130', 'bye']


def modules():
    """QEMU's -initrd for the tree, a symbolic link as one more path of its
    target's module, as os-run.sh does it."""
    root = os.path.join(HERE, 'build/root')
    files, links = [], {}
    for d, _, fs in os.walk(root):
        for f in fs:
            path = os.path.join(d, f)
            rel = path[len(root):]
            if os.path.islink(path):
                links.setdefault(os.path.realpath(path)[len(root):], []).append(rel)
            else:
                files.append(rel)
    return ','.join(' '.join([f'build/root{rel}', rel] + sorted(links.get(rel, []))) for rel in sorted(files))


USB = ['-device', 'qemu-xhci,id=xhci', '-device', 'usb-kbd,bus=xhci.0']


def run(keys, want, label, extra=(), options=''):
    with tempfile.TemporaryDirectory() as tmp:
        sock = os.path.join(tmp, 'monitor')
        serial = os.path.join(tmp, 'serial')
        cmd = ['qemu-system-x86_64', '-accel', 'kvm', '-accel', 'tcg', '-cpu', 'max', '-m', '512',
               '-kernel', 'build/os.bin', '-initrd', modules(), '-append', 'keymap=fi' + options,
               '-serial', 'file:' + serial, '-display', 'none', '-no-reboot', '-nic', 'none',
               '-device', 'isa-debug-exit,iobase=0xf4,iosize=0x04',
               '-monitor', f'unix:{sock},server,nowait', *extra]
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
            for k in keys:
                if k.startswith('sleep:'):
                    time.sleep(float(k[6:]))
                    continue
                m.sendall(f'sendkey {k}\n'.encode())
                m.recv(65536)
                time.sleep(0.03)
            q.wait(timeout=30)
        finally:
            if q.poll() is None:
                q.kill()
                q.wait()
        text = open(serial, 'rb').read().decode('utf-8', 'replace').replace('\r', '')
    status = 0
    for w in want:
        shown = w.replace('\x08', '^H').replace('\n', '\\n')
        if w in text:
            print(f'ok    {label}: {shown}')
        else:
            print(f'FAIL  {label}: {shown}')
            status = 1
    if status:
        print('--- serial\n' + text)
    return status


def main():
    status = run(KEYS, ['interrupts: IO-APIC'] + WANT, 'keyboard')
    status |= run(KEYS, ['interrupts: 8259'] + WANT, 'keyboard, 8259', options=' noioapic')
    if os.path.exists(os.path.join(HERE, 'build/root/bin/zsh')):
        status |= run(ZSH_KEYS, ZSH_WANT, 'zsh')
    status |= run(KEYS, ['a keyboard'] + WANT, 'usb keyboard', USB)
    return status


if __name__ == '__main__':
    sys.exit(main())
