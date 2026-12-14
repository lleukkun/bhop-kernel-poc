#!/usr/bin/env python3
"""USB hotplug: boots the OS kernel into zsh with an xHCI controller and
plugs devices in and out through QEMU's monitor (device_add, device_del).
A USB stick plugged in becomes sda; it is mounted, read and written, and
pulled out while mounted and the shell's directory: its disk and
partition go from /dev, reads fail with EIO, and umount lets it go. A
second stick plugged in then gets sda again, and what is written to it
e2fsck must find clean. A second USB keyboard plugged in types, and once
it is pulled out the PS/2 one does again.
Needs build/os.bin, build/root with zsh and busybox, mkfs.ext2, e2fsck,
debugfs and sfdisk. Prints ok/FAIL lines like os-test.sh; exits 1 on a
failure."""
import hashlib
import os
import re
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # the top of the tree


def make_stick(path, tree):
    with open(path, 'wb') as f:
        f.truncate(33 << 20)
    subprocess.run(['sfdisk', '-q', path], input=b'start=2048, type=83\n', check=True)
    subprocess.run(['mkfs.ext2', '-q', '-F', '-b', '4096', '-L', 'stick', '-E', 'offset=1048576',
                    '-d', tree, path, '32M'], check=True)


class Machine:
    def __init__(self, tmp, sticks):
        self.out_path = os.path.join(tmp, 'out')
        sock = os.path.join(tmp, 'monitor')
        drives = []
        for name, path in sticks:
            drives += ['-drive', f'if=none,id={name},format=raw,file={path}']
        env = dict(os.environ, USB='1', INIT='/bin/zsh')
        self.q = subprocess.Popen(['./os-run.sh', '-monitor', f'unix:{sock},server,nowait', *drives],
                                  cwd=HERE, env=env, stdin=subprocess.PIPE,
                                  stdout=open(self.out_path, 'wb'), stderr=subprocess.STDOUT)
        deadline = time.time() + 10
        while not os.path.exists(sock):
            if time.time() > deadline:
                raise SystemExit('FAIL  no monitor')
            time.sleep(0.1)
        self.m = socket.socket(socket.AF_UNIX)
        self.m.connect(sock)
        self.m.settimeout(1)

    def text(self):
        raw = open(self.out_path, 'rb').read().decode('utf-8', 'replace')
        return re.sub(r'\x1b\[[0-9;?]*[a-zA-Z]', '', raw).replace('\r', '')

    def wait(self, pattern, count=1, timeout=20):
        """Until pattern (a regular expression) has come count times."""
        deadline = time.time() + timeout
        while len(re.findall(pattern, self.text())) < count:
            if time.time() > deadline or self.q.poll() is not None:
                return False
            time.sleep(0.1)
        return True

    def monitor(self, command):
        self.m.sendall((command + '\n').encode())
        time.sleep(0.2)
        try:
            self.m.recv(65536)
        except socket.timeout:
            pass

    def type(self, line):
        self.q.stdin.write((line + '\r').encode())
        self.q.stdin.flush()

    def keys(self, keys):
        for k in keys.split():
            self.monitor('sendkey ' + k)
            time.sleep(0.03)

    def close(self):
        try:
            self.q.wait(timeout=20)
        finally:
            if self.q.poll() is None:
                self.q.kill()
                self.q.wait()


def main():
    status = 0

    def check(ok, label):
        nonlocal status
        print(('ok    ' if ok else 'FAIL  ') + 'hotplug: ' + label)
        if not ok:
            status = 1

    seq = ''.join(f'{i}\n' for i in range(1, 300001)).encode()
    n_txt = ''.join(f'{i}\n' for i in range(1, 50001)).encode()
    with tempfile.TemporaryDirectory() as tmp:
        tree = os.path.join(tmp, 'tree')
        os.mkdir(tree)
        with open(os.path.join(tree, 'stick.txt'), 'w') as f:
            f.write('hello from a usb stick\n')
        with open(os.path.join(tree, 'seq.txt'), 'wb') as f:
            f.write(seq)
        one, two = os.path.join(tmp, 'one.img'), os.path.join(tmp, 'two.img')
        make_stick(one, tree)
        make_stick(two, tree)
        vm = Machine(tmp, [('one', one), ('two', two)])
        try:
            check(vm.wait(r'root@bunnyhopper'), 'zsh')
            check(vm.wait(r'interrupts: IO-APIC'), 'interrupts by the IO-APIC')
            vm.monitor('device_add usb-storage,bus=xhci.0,drive=one,id=one')
            check(vm.wait(r'usb: port \d+, 46f4:0001, storage'), 'a stick plugged in')
            check(vm.wait(r'sda1: 32 MiB'), 'its partition')
            vm.type('mount -t ext2 /dev/sda1 /mnt && md5sum /mnt/seq.txt | cut -c1-32; '
                    'cp /bin/busybox /mnt/bb && echo copied; cd /mnt')
            check(vm.wait(hashlib.md5(seq).hexdigest()), 'read')
            check(vm.wait(r'copied'), 'written')
            vm.monitor('device_del one')
            check(vm.wait(r'usb: port \d+ unplugged'), 'pulled out')
            check(vm.wait(r'sda1: gone'), 'its partition gone')
            vm.type('cat /mnt/bb > /dev/null; echo cat $?; echo nodes $(ls /dev | grep -c sd); '
                    'cd /; umount /mnt; echo unmounted')
            check(vm.wait(r'Input/output error'), 'reads fail')
            check(vm.wait(r'nodes 0'), 'no /dev/sda')
            check(vm.wait(r'\nunmounted'), 'umount')
            vm.monitor('device_add usb-storage,bus=xhci.0,drive=two,id=two')
            check(vm.wait(r'sda: QEMU', 2), 'another stick: sda again')
            vm.type('mount -t ext2 /dev/sda1 /mnt && seq 1 50000 > /mnt/n.txt; '
                    'md5sum /mnt/n.txt | cut -c1-32; umount /mnt; echo two $?')
            check(vm.wait(hashlib.md5(n_txt).hexdigest()), 'written to it')
            check(vm.wait(r'two 0'), 'and unmounted')
            vm.monitor('device_add usb-kbd,bus=xhci.0,id=kbd')
            check(vm.wait(r'a keyboard', 2), 'a keyboard plugged in')
            vm.keys('e c h o spc h i ret')
            check(vm.wait(r'\nhi\n'), 'it types')
            vm.monitor('device_del kbd')
            check(vm.wait(r'usb: port \d+ unplugged', 2), 'pulled out')
            vm.keys('e c h o spc h o ret')
            check(vm.wait(r'\nho\n'), 'the PS/2 keyboard types again')
            vm.type('exit')
            check(vm.wait(r'kernel monitor'), 'zsh exits')
            vm.type('disks')
            vm.type('halt')
            check(vm.wait(r'\nbye'), 'halt')
        finally:
            vm.close()
        text = vm.text()
        check('still held' not in text, 'the first stick let go')
        part = os.path.join(tmp, 'part.img')
        with open(two, 'rb') as f, open(part, 'wb') as p:
            f.seek(1 << 20)
            p.write(f.read(32 << 20))
        fsck = subprocess.run(['e2fsck', '-fn', part], capture_output=True)
        check(fsck.returncode == 0, 'e2fsck clean')
        got = subprocess.run(['debugfs', '-R', 'cat /n.txt', part], capture_output=True).stdout
        check(got == n_txt, 'debugfs reads what was written')
        if status:
            print('--- serial\n' + text)
    return status


if __name__ == '__main__':
    sys.exit(main())
