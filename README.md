# A bare-metal x86-64 kernel in BunnyHopper (proof of concept)

QEMU boots it with Multiboot. `src/arch/x86/boot.S` switches to 64-bit long
mode and calls `kmain` in `kernel.bhop`, which runs with no OS, no libc and no BunnyHopper
runtime:

```
$ ./build.sh && tools/run.sh
Hello from BunnyHopper, in x86-64 long mode!
primes below 200000: 17984 (3967194 cycles)
sha256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
bye
$ echo $?
33
```

It writes to the serial port and the VGA text screen
(`tools/screenshot.py` saves `build/screen.png`; below is one), counts primes with a sieve on the stack, and hashes with
`pkg/digest` (a local copy of bhop-lang/bhop#10). An out-of-bounds write to
the screen slice is caught and reported over serial:

```
KERNEL PANIC [index-out-of-bounds]: index-out-of-bounds
  at kernel.bhop:74:1
```

![The VGA text screen in QEMU](docs/screen.png)

## Mode 13h demos

Two more kernels switch the VGA card to mode 13h (320x200, 256 colours) by
programming its registers through port I/O, since long mode has no BIOS. They
draw each frame into an ordinary array and copy it to video memory at
`0xA0000` with `volatile_store`, so they need a `bhopc` with
bhop-lang/bhop#15. Frames come at 60 a second, paced by the TSC calibrated
against the PIT, because QEMU's VGA does not time its retrace.

**`bunny.bhop`**: a bunny hopping round a checkerboard under the stars, in
software 3D. The mesh is 19 ellipsoids, 4144 vertices and 7272 triangles,
lit per vertex (Lambert, Blinn specular and a rim light), z-buffered,
Gouraud-shaded and dithered into 64-step colour ramps. It stretches on
take-off and squashes on landing, its ears trail and flop, and its shadow
shrinks as it rises. One lap is 16 hops in 12 seconds, and it loops.

![A bunny hopping round a checkerboard, recorded in QEMU](docs/bunny.gif)

The same lap at 60 frames a second: [docs/bunny.mp4](docs/bunny.mp4) (1280x800, H.264).

**`demo.bhop`**: a plasma with palette cycling, which repeats every 256
frames.

![The plasma demo, recorded in QEMU](docs/demo.gif)

```
KERNEL=bunny ./build.sh
qemu-system-x86_64 -accel kvm -kernel build/bunny.bin      # in a window, until closed
KERNEL=bunny tools/run.sh -append once                         # one lap, serial only
KERNEL=bunny tools/record.py                               # build/bunny.gif
KERNEL=bunny FORMAT=mp4 RECORD_ARGS=fps60 tools/record.py  # build/bunny.mp4, needs ffmpeg
```

`tools/record.py` is a [uv](https://docs.astral.sh/uv/) script. It boots the kernel
with `record` on its command line: the kernel then runs on exact time instead
of the clock, announces each frame on the serial port and waits while
`tools/record.py` takes a screendump, so the GIF or video is one exact loop. The
bunny's frames are 1/20 s apart, or 1/60 s with `fps60`; the plasma's are
every fourth of its 256.

## An OS that runs Linux programs

`os.bhop` is a small operating system kernel, in BunnyHopper, that runs
unmodified Linux x86-64 programs (and, on a Raspberry Pi, AArch64 ones:
below). It boots into `/bin/sh`, which is `bsh`,
a shell written in BunnyHopper (`user/bsh.bhop`), on the console (the
serial port, mirrored on the VGA text screen):

- static musl programs, and dynamically linked glibc ones through the real
  `ld-linux-x86-64.so.2`, which finds `libc.so.6` in `/lib/x86_64-linux-gnu`
  and maps it itself; `ld.so` also runs directly (`ld-linux-x86-64.so.2
  ./prog`, or `--list`, which is `ldd`);
- ordinary BunnyHopper programs built by `bhopc build`, runtime and all,
  including the shell, which starts programs with glibc's `posix_spawnp`
  (`clone`, then `execve` in the child) and waits for them with `waitpid`,
  or leaves them running in the background (`prog &`, then `jobs`, `wait`
  and `kill PID` or `kill %N`), and pipelines (`ls /bin | upper`);
- processes, running at once: `fork` (the child shares every private
  page with its parent, copy-on-write: whichever writes first gets its own
  copy), `vfork` and `clone` (the parent waits until the child calls
  `execve` or ends, as for `vfork`, since the two share a stack), `execve`,
  `wait4`, `waitid`, `kill`. Each task has its own kernel stack, and tasks
  switch inside the kernel, round-robin, after the scheduler of
  [zsos](https://github.com/ztane/zsos) (C++, i386): the timer (the PIT on IRQ 0, at 1000 Hz) ends
  a program's time slice every 10 ms, and a task waiting for a child, a
  key or the clock blocks until it comes. A thread that lowers its nice
  (`setpriority`, as PulseAudio does) runs first when it is ready, from
  the next tick, on a budget: half the CPU at most. The rest take their
  turns as before, the one it cut short going on first. The kernel itself is never
  preempted: it runs with interrupts off, and halts when nothing is ready;
- a file tree from the Multiboot modules (QEMU's `-initrd`), each given
  its path (and more paths, as links), with directories (`getdents64`,
  `chdir`, `getcwd`, `openat` relative to a directory, `..`), `/tmp`,
  `/root` and `/dev/console`, `/dev/null`, `/dev/zero`, `/dev/urandom` and
  `/dev/fb0`. It lives in memory and can be written: a file's bytes are
  pages of a page cache (`src/kernel/pages/`, a tree of two levels: up to 1 GiB a
  file with 4 KiB pages), holes take none, and a module's bytes are read
  where they were loaded until a page of them is written to, which copies
  that page; files and directories can be created, truncated, appended to,
  renamed and removed, and one removed while open lives until it is
  closed. `execve` runs a script with the interpreter its `#!` line names;
  bsh runs `sh -c LINE` and `sh FILE`, which is what zsh does with a script
  without one;
- `/dev/fb0`, the Linux framebuffer interface over VGA mode 13h: opening it
  switches to 320x200 in 256 colours, `mmap` maps the frame into the
  program, and the fbdev `ioctl`s work (`FBIOGET_VSCREENINFO`,
  `FBIOGET_FSCREENINFO`, `FBIOPUTCMAP`, `FBIO_WAITFORVSYNC`, ...). When the
  program ends, the text screen comes back, font, palette and contents.
  `fbbunny` is the hopping bunny, as a program in user mode;
- `src/kernel/mm/mm.bhop`: a buddy allocator for physical memory, from the Multiboot
  memory map, and four-level page tables. Every physical page has an entry
  in one contiguous frame table, placed in RAM at boot (as zsos does it):
  whether it is RAM, whether it starts a free block and of what order, and
  how many own it. A page shared by mappings, or by a file and a mapping,
  is freed with its last owner. Each process gets its own address space,
  freed when it exits; `mem` in the kernel monitor shows that every page
  came back. Anonymous memory (`mmap`, `brk`, `mprotect` over nothing) is
  made a page of zeros at its first touch, and a private mapping of a file
  is read in as it is touched (with the 16 pages around a page that the
  page cache has already), mapping the cache's pages, copy-on-write when
  writable, so that processes mapping one library share its pages. RAM above the 1 GiB
  `src/arch/x86/boot.S` maps joins the direct map (2 MiB pages), all of it. Memory
  below 4 GiB and above it are two zones: allocations take the memory
  above first, keeping the memory below for devices that reach only 32-bit
  addresses (`mm.alloc_dma32`: the IDE controller's tables and bounce
  buffers). The free lists' links are in the frame table and RAM is
  handed over in 4 MiB blocks, so free memory isn't written to: a
  virtual machine's host backs it only when it is used, and the kernel
  reaches its shell in a quarter of a second with 8 GiB as with 512 MiB.
  `MEM=8G ./os-run.sh` gives QEMU more than its default 512 MiB;
- `src/kernel/elf/elf.bhop`: the ELF loader (`PT_LOAD`, `PT_INTERP`, position-independent
  files) and the initial stack with argv, envp and the auxiliary vector;
- threads (`clone` with `CLONE_VM`, `CLONE_THREAD`, `CLONE_SETTLS`,
  `CLONE_CHILD_CLEARTID` and the rest that glibc's `pthread_create` asks
  for), with futexes that block (`FUTEX_WAIT`, `FUTEX_WAKE`, timeouts);
  open files and descriptor tables shared and counted as Linux does
  (`dup`, `dup2`, `O_CLOEXEC`, fork's copy);
- pipes (`pipe2`, blocking or `O_NONBLOCK`, end of file, `SIGPIPE`), and
  waiting on many descriptors: `poll`, `ppoll`, `select`, `pselect6`,
  `epoll` (level-triggered, edge-triggered with `EPOLLET`, `EPOLLONESHOT`,
  one epoll in another) and
  `pidfd_open`. That is what
  BunnyHopper's std needs for `os.Command`: `user/capture.bhop` runs a
  program with `Command.output()`, which waits for it on a pidfd from a
  second thread;
- what Wayland needs: Unix stream sockets (`socketpair`, or `bind` to a name
  in the tree, `listen`, `connect`, `accept4`), with open files passed in
  `SCM_RIGHTS` and the peer's pid in `SO_PEERCRED`; `memfd_create`,
  `fallocate` and `MAP_SHARED` (a file's own pages, seen by every process
  that maps it, a child after `fork` too) and `mremap` (a mapping shrinks,
  grows, or moves to grow: a shared mapping of a file with the file's
  pages, the descriptor closed or not); `eventfd`, `timerfd` and
  `signalfd` (a signal every thread blocks stays pending for it, even one
  ignored by default, as `SIGCHLD`). A netlink socket takes what it is sent
  and never has anything to read. `user/unix.c` checks them all;
- pseudo-terminals: `/dev/ptmx` makes one at each open, its slave
  `/dev/pts/N` (`TIOCGPTN`, `TIOCSPTLCK`, `TIOCGPTPEER`, so `openpty` and
  `forkpty`, musl's or glibc's), with a line discipline of its own between
  them as the console has (canonical lines with erase and kill, echo,
  `\n` as `\r\n`, Ctrl-C and its kin to the foreground process group,
  raw mode), a window size that sends `SIGWINCH`, a controlling terminal
  for a session (`/dev/tty` is it) and a hang-up each way. `user/pty.c`
  checks them, a shell in one too;
- signals as Linux has them: actions per process and masks per thread,
  handlers that run on the program's stack in an `rt_sigframe` with every
  register and the FPU state, `rt_sigreturn`, `SA_RESTART` (a blocking
  call starts again) or `EINTR`, `SA_NODEFER`, `SA_RESETHAND`,
  `sigsuspend`, `SIGCHLD`, and faults that go to a handler if there is
  one or end the program with the signal Linux would send. Stop signals
  stop a process, all its threads, until `SIGCONT`, and `wait4` and
  `waitid` tell the parent (`WUNTRACED`, `WCONTINUED`): job control;
- process groups and sessions (`setpgid`, `setsid`, `kill` to a group),
  and a terminal: termios kept and obeyed (canonical lines with erase,
  kill and word erase, or raw bytes with `VMIN`/`VTIME`; echo; `ISIG`, so
  Ctrl-C, Ctrl-\ and Ctrl-Z signal the foreground process group, which
  `TIOCSPGRP` sets), `FIONREAD`, and a console that is readable for poll
  only when something typed can be read;
- the screen is a terminal as `TERM=linux` describes: UTF-8 shown in code
  page 437, and the Linux console's escape sequences (cursor movement,
  erasing, inserting and deleting characters and lines, scrolling regions,
  colours). The keyboard is the PS/2 one (IRQ 1) as well as the serial
  port, with US and Finnish keymaps (`keymap=fi` on the kernel's command
  line, or `keymap fi` in the monitor), AltGr, dead keys and Caps Lock;
  arrows and the like send their escape sequences, Alt sends ESC first;
- `os.bhop`: ring 3 through `syscall`/`sysretq` (and `iretq`, when
  `rt_sigreturn` must restore every register) and a TSS, about 130 Linux
  system calls, and stack pages added on demand.

### zsh

The file tree has this machine's zsh, with the libraries, modules and
terminfo entry it needs, and busybox (if this machine has a static one)
for the usual commands: its applets are links, which the kernel gets as
more paths of one module. zsh runs interactively, on the serial port or on
the screen and keyboard: its line editor in raw mode, colours, history,
Tab completion, job control (Ctrl-C, Ctrl-Z, `bg`, `fg`, `jobs`, `kill
-STOP`), pipelines of busybox programs,
redirection to files, scripts, `vi` and `less`, and its history file in
`/root`, for as long as the machine runs. Type `zsh` at bsh's prompt, or
boot into it with `INIT=/bin/zsh ./os-run.sh` (the kernel's `init=`
option). `tests/os-zsh-test.sh` boots into zsh and checks a session of it.

### Disks and ext2

`src/drivers/blk/` finds the disks on the two IDE channels (ATA) and the
partitions in their MBR or GPT. They are read and written by bus-master
DMA when the kernel finds the PCI IDE controller (in legacy mode, as
QEMU's PIIX is): a command moves up to 64 KiB straight to or from memory,
and with the IO-APIC the task sleeps until IRQ 14 or 15 says it is done.
Without it, for a disk that can't, or with the kernel option `noidedma`,
they go by PIO, which a failed DMA request also falls back to. On QEMU a
40 MiB `dd` from `/dev/hda` takes 0.16 s by DMA and 3.7 s by PIO, 8 MiB to
it 0.03 s and 22 s. The disks are `/dev/hda`, `/dev/hda1`, ...,
`/dev/hdd`, which can be read, written and seeked as files. `src/kernel/ext2/` reads
and writes the second extended file system on any of them (revisions 0
and 1, blocks of 1 to 4 KiB, single, double and triple indirect blocks;
`filetype`, `sparse_super`, `large_file`; an indexed directory is read as
the plain one it also is, and loses its index when written to). `mount -t
ext2 /dev/hda /mnt` (`-o ro` for read-only) puts it in the file tree on an
empty directory; then everything works there as in memory: reading,
writing, creating, `mkdir`, `rm`, `rmdir`, `mv` (across file systems
too, by copying), `ln` and `ln -s` (symbolic links are followed),
`chmod`, `chown`, `touch` and `truncate`, programs and scripts run from
it, `df`, `sync` and `fsync`. `umount` writes everything and marks it
clean; so does `halt`. `/proc/mounts` says what is mounted where.

How: a file on a disk is a node of the file tree like the others, found
when a path is looked up and let go when the table is full and nothing
uses it. Its pages are in the page cache, as a file in memory has them:
each is read from the disk when it is first used, up to 32 pages after
it in the same disk command (read-ahead), so `read`, `write`, `mmap` and
`execve` work on it as on the others, and programs start without being
read whole. The pages stay when the file is closed, for the next to open
it or start it; when free memory falls below a sixteenth of it, pages go
until twice that is free, least recently used first as a clock tells it
(each page has a used bit, set when it is read and cleared as the clock
goes past; a page read ahead and never read goes at the first pass).
Only pages that haven't changed and that no process has mapped go, of
open files as well as closed ones, so one file bigger than memory can be
read through (both `libxul.so`, 189 MB, and `omni.ja` held open and read
twice in 106 MB). `Cached` in `/proc/meminfo` counts them, and `mem` in
the kernel monitor lets them go before it counts. The changed pages go back to
the disk at its last close, at `fsync`, `sync` and `umount`, then its
size (a file cut short and grown again reads as zeros where it grew, on
the disk too). Directories change on the disk at once. Metadata goes
through a cache of 64 blocks, written back after every system call; file
data moves between the disk and the pages directly. If writing a file
fails, it keeps its old length and blocks (but not what was already
overwritten in place), its pages stay changed, and `fsync` says so; if writing metadata fails, the file system is not marked clean at
`umount`. The kernel reads the CMOS clock at boot for the files' times
(and `date`).

`DISK=FILE ./os-run.sh` makes FILE the first disk (`DISK2` to `DISK4` the
others). `tests/os-ext2-test.sh` makes four images with `mkfs.ext2`, one with
an MBR and one with a GPT, uses them from zsh (with a write that fails on
purpose, through QEMU's `blkdebug`), and then checks them with `e2fsck`
and `debugfs`.

### Interrupts and waiting for disks

`src/arch/x86/apic/` enables the local APIC and, from ACPI's MADT (`src/kernel/acpi/` finds the
tables), the IO-APIC, which then takes the timer's and the PS/2
keyboard's pins instead of the 8259 (masked): ISA IRQ 0 is input 2 on
QEMU's PC, as the MADT's override says. Without an IO-APIC, or with the
kernel option `noioapic` (`KARGS=noioapic ./os-run.sh`), the 8259 keeps
them and comes through the local APIC (virtual wire). `src/arch/x86/apic/` is the x86
part; an arm64 kernel would have its GIC's distributor and ITS instead.

IDE's bus-master DMA takes 32-bit addresses, so a transfer to or from
memory above 4 GiB goes through a 128 KiB bounce buffer below. The AHCI
and xHCI drivers use 64-bit addresses, and say so and pass a controller
over if it can't take them and there is RAM above 4 GiB.

The xHCI and AHCI controllers interrupt by MSI (or MSI-X), which
`pci.enable_msi` sets up with an address and data the kernel gives it:
here the local APIC's. A request to a disk
sleeps, `io_sleep`, until its interrupt wakes it, and other tasks run
meanwhile; without MSI the drivers poll. The USB keyboard's reports come
by interrupt too. The kernel monitor's `disks` counts the interrupts.

Kernel code runs with interrupts off and tasks switch only where they
block, so a task waiting for its disk in the middle of, say, writing a
file must keep others out of the file system: a task in the kernel holds
one lock, from its system call or exception until it goes back to its
program, and gives it up when it blocks for anything but its disk (a
pipe, a child, a signal, its time slice), taking it again when it runs.
Interrupts do what they are for before the lock: a disk's interrupt may
be what the lock's holder waits for.

### SATA

`src/drivers/ahci/` drives the disks on an AHCI controller by DMA: each port with a
disk is given a command list, received-FIS area and command tables, and
IDENTIFY tells its size, model and whether it can queue commands (NCQ).
One that can gets a request bigger than one command (64 KiB) as several
READ or WRITE FPDMA QUEUED commands, on tags of their own, issued
together; one that can't, as DMA EXT commands in turn. They are
`/dev/sda`, `/dev/sdb`, ... (before USB sticks), with their MBR or GPT
partitions. Reading and writing a disk device goes through a buffer of up
to 1 MiB, so `dd bs=1M` reaches a SATA disk as 16 queued commands at once;
the kernel monitor's `disks` says how many it has queued at most.
`SATA=FILE ./os-run.sh` adds QEMU's AHCI controller with FILE on it;
`tests/os-sata-test.sh` checks files, raw megabytes and the queue.

### USB

`src/drivers/pci/` finds the PCI devices (through the bridges too) and sizes their
memory regions; `mm.map_device` maps a device's registers, uncached, where
the direct map would have them. `src/drivers/usb/` drives an xHCI controller
(`usb_x86_64.bhop`; on the Pi, the DWC2 in `usb_aarch64.bhop`): it is
reset, given its command ring, event ring and device contexts, and the
devices on its ports are reset, addressed, their descriptors read, and
configured. Its events come by interrupt (by the timer without MSI).
What is above the controller (`usb.bhop`) is shared by both. Six kinds
of device are driven:

- keyboards (up to four), in the HID boot protocol: their reports become key presses
  and releases, which go through the PS/2 keyboard's scancodes and so its
  keymaps (`keymap=fi`, AltGr, dead keys and all);
- mice (up to two), in the HID boot protocol: their motion, buttons and
  wheel go to `/dev/input/event1`, the PS/2 mouse's device;
- hubs: their ports are ports too, named 1.2 (port 2 of the hub on root
  port 1), with what is on them plugged in and out like the rest;
- Ethernet adapters (CDC ECM, QEMU's `usb-net`): the network card, when
  there is no e1000; how the Pi gets a network in QEMU;
- speakers (USB Audio Class, QEMU's `usb-audio`): the Pi's sound card,
  on its DWC2 (the PC's xHCI driver has no isochronous transfers);
- mass storage (USB sticks), bulk-only transport with SCSI commands
  (INQUIRY, READ CAPACITY, READ and WRITE (10), SYNCHRONIZE CACHE): each
  is a block device, `/dev/sda`, with its MBR or GPT partitions, which
  ext2 mounts like any other. Sticks with 4 KiB sectors work too: `src/drivers/blk/`
  counts in 512-byte sectors for everything above it and in the disk's
  own blocks for its driver, reads partition tables in those, and goes
  through a buffer, reading the blocks around and writing them back, for
  what isn't on whole blocks (ext2's superblock, file systems of 1 KiB
  blocks). The AHCI driver takes a disk's sector size from IDENTIFY as
  well, but QEMU's SATA disks have only 512-byte sectors to try it on.

Devices can be plugged in and pulled out as it runs: the controller's
port change events wake a kernel task (`usb`), which attaches what was
plugged in (a stick gets the first `sdX` free, its partitions read and
its nodes made in `/dev`) and takes away what was pulled out. A stick's
disk and partitions go from `/dev` and their requests fail with EIO, a
file system mounted from it included, until `umount` lets it go; once
nothing refers to them their numbers and name are free for the next.
`tests/os-hotplug-test.py` plugs sticks and a keyboard in and out through
QEMU's monitor (`device_add`, `device_del`).

`USB=1 ./os-run.sh` adds QEMU's xHCI controller and USB keyboard,
`USBDISK=FILE` a USB stick, `USBBS=4096` with 4 KiB sectors. `tests/os-usb-test.sh` copies megabytes to a stick
and back and checks it with `e2fsck`; `tests/os-keys-test.py` types on the USB
keyboard too.

### The network: TCP/IP

`src/drivers/e1000/` drives Intel's 8254x and 82574L Ethernet cards, which are QEMU's
`e1000` and `e1000e`. Each card gets 128 receive and 128 transmit
descriptors with 2 KiB buffers. It interrupts by MSI if it has MSI (the
e1000e), otherwise by its PCI pin through the IO-APIC, on the line the
firmware wrote into its configuration space. With neither, the kernel
polls it on every timer tick. It also interrupts, throttled, when a frame
has gone, which the kernel doesn't need but QEMU's user network does: it
answers a SYN once its own connection on the host is made, which its
main loop notices only when something wakes it, half a second later
otherwise; the card's throttling timer does (Linux's driver throttles by
default). Each new connection, and each DNS question, waited that half
second before. `src/kernel/net/` is the IPv4 stack:

- ARP, with a table of 32 addresses and room for 8 frames waiting for an
  answer. After DHCP the stack announces its address.
- ICMP echo, and port unreachable both ways: a UDP send to a closed port
  gets `ECONNREFUSED`.
- UDP and TCP. TCP has the MSS option, 64 KiB send and receive rings, and
  a window. Retransmission timeouts follow RFC 6298's RTT estimates;
  after a timeout or three duplicate ACKs it goes back N. It probes a
  zero window, keeps `TIME_WAIT` for 2 s, and accepts backlogs up to 128.
- Loopback: `127.0.0.0/8` and the stack's own address, through a 256 KiB
  queue.
- A DHCP client. It prints `net: 10.0.2.15/24 via 10.0.2.2, DNS 10.0.2.3`
  and writes `/etc/resolv.conf`.

`AF_INET` sockets, stream and datagram, work through the same calls as
Unix sockets:

- `connect` (non-blocking too, with `EINPROGRESS`), `bind`, `listen`,
  `accept4`, `shutdown`, `getsockname`, `getpeername` and `getsockopt`
  (`SO_ERROR` and the rest);
- the `send` and `recv` family including `sendmmsg` and `recvmmsg`, with
  `MSG_PEEK`, `MSG_WAITALL`, `MSG_TRUNC` and `MSG_NOSIGNAL` (otherwise
  `EPIPE` and `SIGPIPE`);
- `FIONREAD`, `FIONBIO`, and readiness for `poll`, `select` and `epoll`.

Netlink's routing family answers dump requests for the links (`lo`, and
`eth0` with a card), their IPv4 addresses and the routes. glibc needs
this: `getaddrinfo` asks which addresses the machine has before it sorts
the answers, and aborts on an empty reply. `getifaddrs` and Firefox ask
too. Other requests get `EOPNOTSUPP`, nothing can change the network this
way, and no notifications are sent.

The boot tree has BusyBox's `wget`, `nc`, `httpd`, `nslookup` and
`telnet`, plus an `/etc/hosts`. `user/inet.c` checks the stack over
loopback, 33 checks in `tests/os-test.sh`; with an `ADDRESS:PORT` argument it
fetches a page over HTTP. `user/resolve.c`, built against glibc, prints
what `getifaddrs` and `getaddrinfo` see. `tests/os-net-test.sh` boots with each card on QEMU's
user network, with a web server on the host:

- the guest fetches a page and 8 MiB from the host (checked by SHA-256),
  and looks up a name through QEMU's DNS;
- glibc lists the interfaces' addresses and resolves a name, both through
  netlink;
- the host fetches a page and 4 MiB from BusyBox `httpd` in the guest,
  through a forwarded port.

The kernel monitor's `net` shows the address, packet counts, the card's
rings and interrupts, and every socket with its state. There is no IPv6,
no IP fragments (they are dropped), no congestion control, and no
window scaling, SACK or timestamps.

`NIC=e1000` picks the card (`e1000e` is the default; `none` gives no
card), and `HOSTFWD=tcp:127.0.0.1:8080-:80` forwards a host port to the
guest.

![zsh on BunnyHopper OS, on the VGA screen](docs/os-zsh.png)

![zsh: colours, a script with #!, files in /tmp, a background job](docs/os-zsh-session.png)

![bsh, the shell in BunnyHopper, on BunnyHopper OS](docs/os-screen.png)

![fbbunny: the bunny from a user-mode program, through /dev/fb0](docs/os-fb.png)

[docs/kernel-demo.mp4](docs/kernel-demo.mp4): a screencast of a session: the shell, `fork`, a crash, a
BunnyHopper program, and `fbbunny` on the framebuffer and back.

```
KERNEL=os ./build.sh
BHOPC=... user/build.sh            # the programs, into the file tree build/root
./os-run.sh                        # the console on this terminal; exit, then halt, to stop
INIT=/bin/zsh ./os-run.sh          # zsh instead of bsh
KEYMAP=fi ./os-run.sh -display gtk # the screen in a window, a Finnish keyboard
tests/os-test.sh                   # a scripted session, checked, then the two below
tests/os-zsh-test.sh               # a zsh session over the serial port
tests/os-ext2-test.sh              # disks and ext2, checked with e2fsck
tests/os-usb-test.sh               # a USB stick, checked with e2fsck
tests/os-sata-test.sh              # a SATA disk: files, raw dd, NCQ
tests/os-hotplug-test.py           # USB sticks and a keyboard plugged in and out
tests/os-net-test.sh               # TCP/IP: both ways between the host and the guest, both cards
tests/arm64-test.sh                # the Raspberry Pi 4's kernels (docs/arm64.md)
tests/arm64-weston-test.sh         # Weston on the Pi (ARCH=arm64 user/weston.sh)
HOSTFWD=tcp:127.0.0.1:8080-:80 ./os-run.sh   # the host's port 8080 to the guest's 80
SATA=disk.img ./os-run.sh          # disk.img on an AHCI controller, as /dev/sda
USB=1 USBDISK=stick.img ./os-run.sh   # a USB keyboard, and stick.img as /dev/sda
DISK=disk.img ./os-run.sh          # disk.img as /dev/hda: mount -t ext2 /dev/hda /mnt
user/firefox.sh                    # Firefox on a disk of its own, build/firefox.img (below)
./os-desktop.sh            # straight into Weston and Firefox, behind the splash screen
tests/os-keys-test.py              # typing on the PS/2 keyboard: to bsh, then to zsh
tests/os-screenshot.py             # build/os-screen.png and build/os-fb.png
tests/os-screenshot.py raw:zsh shot:4:z 'raw:ls /bin' shot:1:zsh   # zsh, as build/zsh.png
```

```
/$ ls
bin/    dev/    etc/    lib/    lib64/
/$ cd /bin
/bin$ ls -l
   506608  bhello
   263568  crash
   670360  fbbunny
   302528  fork
...
/bin$ /lib64/ld-linux-x86-64.so.2 ./hello-glibc "one arg"
Hello from a dynamically linked glibc program on BunnyHopper 0.2 (x86_64)!
  argv[0] = "./hello-glibc"
  argv[1] = "one arg"
...
[/lib64/ld-linux-x86-64.so.2 exited with 3]
/bin$ crash
crash: segmentation fault at 0x0 (rip 0x1002596)
[crash killed by signal 11]
/bin$ fork
child 5 of 4: counter 100, heap "child's"
parent 4: child 5 exited with 7; counter 1, heap "parent's"
/bin$ fbbunny 5
fbbunny: 338 frames in 5007 ms
/bin$ cd /
/$ spin a 3 &
[1] 2
/$ spin b 3 &
[2] 3
/$ wait
a 1 (269 rounds)
b 1 (257 rounds)
a 2 (291 rounds)
b 2 (288 rounds)
a 3 (261 rounds)
[1] done: spin (pid 2)
b 3 (310 rounds)
[2] done: spin (pid 3)
/$ spin job 100 &
[1] 4
/$ spin fg 100
...
^C
[spin killed by signal 2]
/$ job 15 (364 rounds)
kill %1
/$ wait
[1] done: spin (pid 4)
[spin killed by signal 15]
/$ exit
kernel monitor: type help
kernel> strace fork
...
[8 57(0x1008788, 0x10005b0, 0x7fffffffed50) = 0x9]
[9 218(0x1008784, 0x10005b0, 0x7fffffffed50) = 0x9]
[9 14(0x2, 0x7fffffffed50, 0x0) = 0x0]
[8 14(0x2, 0x7fffffffed50, 0x0) = 0x0]
[8 14(0x2, 0x7fffffffecd0, 0x0) = 0x0]
[9 14(0x2, 0x7fffffffecd0, 0x0) = 0x0]
...
child 9 of 8: counter 100, heap "child's"
[9 20(0x1, 0x7fffffffcd00, 0x2) = 0x2a]
[9 231(7)]
[8 61(0x9, 0x7fffffffee0c, 0x0) = 0x9]
...
parent 8: child 9 exited with 7; counter 1, heap "parent's"
```

`spin` keeps the CPU busy for 100 ms between lines, with no system call
that could give it up, so the two take turns only because the timer
takes it from them; each gets half as many rounds done as one alone. In
the strace, the parent's `fork` (57) returns the child's pid, 9, and then
both run: their system calls alternate until the parent's `wait4` (61)
waits for the child to `exit`.

`user/build.sh` builds the musl programs with zig's C compiler
(`uvx --from ziglang==0.13.0`), the glibc ones with this machine's `cc`,
copying its `ld.so` and libraries, and the BunnyHopper ones (`bsh`,
`bhello`, `capture`, `fbbunny`) with `$BHOPC`, then zsh and busybox (above).
`os-run.sh` gives each file of `build/root` to QEMU as a module, with its
path after its name, and the paths of the links to it after that.

The shell starts programs with `posix_spawnp` and `waitpid` rather than
std's `os.Command`, which works here too (`capture`), because it needs
what `os.Command` doesn't offer: signal dispositions for the child and
descriptors for pipelines (`ls | upper`; builtins in a pipeline run in a
`fork` of the shell).

To make room for programs in the lower half, `src/arch/x86/boot.S` maps physical memory
three times (identity, a direct map at `0xFFFF800000000000`, and the
kernel's own addresses at `0xFFFFFFFF80000000`, where everything is linked
now), and the image is a flat binary that the Multiboot header describes,
since QEMU loads only 32-bit ELF.

### Sound

`AUDIO=pa ./os-run.sh` gives the machine an Intel HD audio card, played
through this machine's PulseAudio (`AUDIO=wav,path=out.wav` records it
instead; any QEMU audio backend goes). `os-desktop.sh` sets `AUDIO=pa`
unless told `AUDIO=none`. The driver, `src/drivers/hda`, finds the codec's
way from a converter to an output pin (a speaker first, then a line out,
then headphones), unmutes it, and plays from a ring of 16 periods of
4 KiB, an interrupt each, which it zeroes behind what has played: a
writer that falls behind leaves silence, not the sound before it again.

Programs see it as `/dev/dsp`, the OSS interface: `write` blocks while
the ring is full (or `EAGAIN`), `poll` says when a period fits, and the
`SNDCTL_DSP_*` calls set the rate (8 to 192 kHz, as the codec takes),
mono or stereo, the fragments a writer may fill (`SETFRAGMENT`), and
report what is queued (`GETOSPACE`, `GETODELAY`, `GETOPTR`); `SYNC` and
`close` let it play out. 16-bit samples only. `tone [HZ [SECONDS [RATE
[CHANNELS]]]]` plays a sine wave on it (`tone -r` writes one to its
output instead).

`user/pulse.sh` adds PulseAudio 16.1 (Ubuntu's, pinned: its
`module-oss` plays to `/dev/dsp`) to the tree, with `pactl` and `pacat`,
and `/bin/pulse` to start it; the desktop starts it. Firefox plays to
it, from its parent process: its content processes reach that over
AudioIPC, Rust's mio on a socket pair, edge-triggered epoll and all.

`tests/os-sound-test.sh` records what the card plays to a WAV file and checks
each sound's length, pitch and smoothness: tones of `tone`'s at 48 and
44.1 kHz, mono and stereo, one that leaves the card waiting, one through
PulseAudio, and an 8 s video with sound in Firefox, to its end. (Firefox
leaves a hole of 7.5 ms 13 ms into the sound, the same in every run, made
before it reaches the card: the card's queue stays full.)

### bhopc on the OS

`user/toolchain.sh` makes `build/toolchain.img` (65 MiB): `bhopc`
itself, the `gcc` driver, `collect2` and `ld` it links with, `cc1` (gcc's
C compiler), `as` and `objcopy` (and the libraries they need, found
through their `RPATH`), the C start files and static libraries a program
links against, and this project's tree in `bunnyhopper/`, as far as
the kernel and the shell need it. Mounted at
`/opt/toolchain` (`os-desktop.sh` gives it as hdb, and zsh has
`/opt/toolchain/bin` on its path), it builds BunnyHopper programs on the
OS, and the OS itself:

```
DISK=build/toolchain.img INIT=/bin/zsh ./os-run.sh
/# mount -t ext2 -o ro /dev/hda /opt/toolchain
/# cd /tmp && bhopc build /opt/toolchain/hello.bhop -o hello && ./hello
hello from BunnyHopper, built on BunnyHopper OS
/# cp -r /opt/toolchain/bunnyhopper /tmp/b && cd /tmp/b && KERNEL=os ash ./build.sh
built build/os.bin
```

(`ash`, since `/bin/sh` is `bsh`.) `hello` builds in a tenth of a
second, and the whole kernel in 2 s: `os.bhop` and `kernel/core` with `bhopc`, `shims.c`
with `cc1`, the `.S` files with `as`, the splash screen's logo with
`tools/png2bgra.bhop` (built first), then `ld` and `objcopy`.
`tests/os-toolchain-test.sh` builds the kernel on the OS and on the host,
in the same place with the same `bhopc`, checks that the two `os.bin`
are the same byte for byte, and boots the one built on the OS
(`OSBIN=FILE ./os-run.sh` boots another kernel than `build/os.bin`).

`/proc/tasks` lists every thread: its pid and process, whether it runs
or waits (and on what), its last system call and its name (`prctl
PR_SET_NAME`, which Firefox gives its threads). Ctrl-T on the console has
the kernel print the same, and who holds the kernel lock, from the timer's
tick: for a system whose shell is stuck (Linux has SysRq-t).

CPU time is counted as Linux counts it, per thread, in nanoseconds: in
its program (user time) where it enters the kernel, and in the kernel
(system time) where it goes back or another task runs; waiting with
nothing to run counts for no one. A process's time includes its ended
threads', and its children's once it waits for them. `getrusage`
(`RUSAGE_SELF`, `RUSAGE_CHILDREN`, `RUSAGE_THREAD`), `times`, `wait4`'s
and `waitid`'s usage, the CPU-time clocks of `clock_gettime` and
`/proc/PID/stat` report it, so zsh's `time` does: building the kernel on
the OS takes `1.08s user 0.75s system 98% cpu 1.856 total`. `user/cputime`
checks them.

## AArch64: a Raspberry Pi 4

The first kernel also builds for AArch64 and boots on QEMU's Raspberry Pi 4B:
the same `kernel.bhop`, with `arch/machine`'s AArch64 file for the hardware
(the PL011 UART, the generic timer) and `src/arch/arm64/` to start it (EL1,
the MMU and caches, three cores parked).

```
$ tools/build-qemu.sh && ARCH=arm64 ./build.sh && ARCH=arm64 tools/run.sh
Hello from BunnyHopper, in AArch64 EL1!
on Raspberry Pi 4 (BCM2711, Cortex-A72)
primes below 200000: 17984 (169469 timer ticks)
sha256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
bye
```

`build/arm64/kernel8.img` is the same for a real Pi's firmware, and the image
tells a Pi 5 from a Pi 4 by its CPU. The OS kernel's AArch64 parts grow in a
bring-up kernel, `src/pi.bhop` (`KERNEL=pi`): so far the GIC and the timer's
tick, RAM from the firmware, and `user/hello.c` built for AArch64 musl,
running at EL0 through the OS's own `kernel/mm` and `kernel/elf`, which
now serve both architectures.

The OS kernel itself builds for the Pi too (`KERNEL=os ARCH=arm64`), from
the same `kernel/core` module: what differs is in `core_x86_64.bhop` and
`core_aarch64.bhop` (the entry and exit, the frames and signal frames, the
console, interrupts, the boot's memory and files), and AArch64's system
calls are translated to the x86-64 numbers the core dispatches on. Its
tree (`ARCH=arm64 user/build.sh`) is the test programs built for AArch64
musl, glibc's dynamic programs and zsh, BunnyHopper's own (`bhello`,
`capture`, and `bsh` as `/bin/bsh`, with `BHOPC`), and Ubuntu's static
busybox, the packages pinned, and it boots into busybox's shell:

```
$ ARCH=arm64 user/build.sh && KERNEL=os ARCH=arm64 ./build.sh && KERNEL=os ARCH=arm64 tools/run.sh
BunnyHopper OS: a kernel in BunnyHopper that runs Linux programs
interrupts: GIC-400, 224 lines; the timer on PPI 27, at 1000 Hz
...
~ # uname -m; ls /bin | wc -l; inet | tail -1
aarch64
109
inet: all ok
```

It has the screen (the text console, and DRM with mode setting and page
flips on the firmware's framebuffer), SD cards, USB keyboards, mice,
hubs and sticks, plugged in and out, the network on a USB Ethernet
adapter, sound on a USB speaker, and Weston (`ARCH=arm64 user/weston.sh`):
QEMU's raspi4b has no PCIe, GENET or sound of the Pi's own. [docs/arm64.md](docs/arm64.md) has
where the port is, and what differs on a Pi 5 (which QEMU doesn't have).

## How

The tree: `src/` holds the kernels and demos in BunnyHopper, their root
files (`os.bhop`, `kernel.bhop`, the demos') at its top, where `bhopc`
finds their imports from (`import "drivers/vga"`), and under it
`arch/x86/` what an arm64 port would replace, `kernel/` the kernel's own
modules, `drivers/` a directory for each driver, `demos/` the demos'
modules and `pkg/digest`. Beside it, `tests/` has the tests, `tools/`
build helpers and the demos' runner and recorder, `user/` the programs
the OS runs and the scripts that build its file tree and disks, and
`docs/` the pictures and notes.

| File | Role |
|---|---|
| `src/arch/x86/boot.S` | Multiboot header; maps 1 GiB three times (above), enables SSE and no-execute, enters long mode with an 8 MiB stack, calls `kmain` with the Multiboot information |
| `src/kernel.bhop` | the kernel, for x86-64 and AArch64: `@export("kmain")`, the hardware through `arch/machine` |
| `src/arch/machine/` | `machine_x86_64.bhop` (COM1 and VGA by port I/O and `int_to_ptr`, the TSC) and `machine_aarch64.bhop` (a Raspberry Pi's PL011, the generic timer): bhopc compiles the one for its target |
| `src/arch/x86/shims.c`, `src/arch/runtime.c` | what BunnyHopper can't express (`inb`/`outb`/`rdtsc`), and what it would get from its runtime, for every architecture: `bhop_panic`, stubs for `@export`'s enter/leave, the allocator and formatting, and `memcpy` & co. |
| `src/pi.bhop`, `src/arch/arm64/gic/` | the OS kernel's AArch64 bring-up (`KERNEL=pi ARCH=arm64`): the GIC-400 and the generic timer's tick, RAM from the firmware, and `user/hello.c` for AArch64 at EL0 through `kernel/mm` and `kernel/elf`, so far |
| `src/kernel/mm/mm_x86_64.bhop`, `mm_aarch64.bhop`, `src/kernel/elf/elf_*.bhop` | what differs: the page tables' entries (`mm` sees x86-64's format, AArch64's descriptors are translated) and the address space's register; the ELF machine |
| `src/arch/arm64/` | the Raspberry Pi 4 and 5: `boot.S` (EL1, the MMU, the exception vectors, `kmain` at `0x80000`), `os.S` (the OS kernel's task switch), `shims.c` (system registers, semihosting's exit, exception reports), `mbox/` (the firmware's mailbox), `linker.ld`; see [docs/arm64.md](docs/arm64.md) |
| `src/arch/x86/linker.ld` | the boot code at 1 MiB, the rest at `0xFFFFFFFF80100000` |
| `build.sh` | `bhopc build --emit-obj`, `cc -ffreestanding -mcmodel=kernel`, `ld`, then `objcopy` to a flat `build/$KERNEL.bin`; `KERNEL=bunny`, `demo` or `os` builds another kernel, with `src/arch/x86/$KERNEL.S` if there is one; `ARCH=arm64` builds `build/arm64/kernel.elf` and `kernel8.img` |
| `src/bunny.bhop`, `src/demo.bhop` | the mode 13h demos (above) |
| `src/demos/hop/hop.bhop`, `src/demos/gfx/gfx.bhop` | the bunny's renderer, and drawing with the 5x7 font: pure computation, shared by `bunny.bhop` in the kernel and `fbbunny.bhop` in user mode |
| `src/os.bhop`, `src/kernel/core/`, `src/arch/x86/os.S`, `src/kernel/mm/`, `src/kernel/elf/` | the OS kernel (above): `os.bhop` is its root, `kernel/core/core.bhop` the kernel, `core_x86_64.bhop` and `core_aarch64.bhop` what differs; `src/arch/x86/os.S` (and `src/arch/arm64/os.S`) has the system call, exception and interrupt entry points and the task switch (`switch_stack`) |
| `src/drivers/blk/blk.bhop`, `src/kernel/ext2/ext2.bhop` | block devices (ATA disks by DMA or PIO, MBR and GPT partitions, 4 KiB sectors, hotplug) and the ext2 file system on them |
| `src/drivers/pci/pci.bhop`, `src/drivers/ahci/ahci.bhop`, `src/drivers/usb/`, `src/kernel/clock/clock.bhop` | the PCI bus and MSI; SATA (AHCI, DMA, NCQ); USB (xHCI or DWC2; keyboards, mice, hubs, sticks, hotplug); the time since boot, for drivers' delays |
| `src/kernel/acpi/acpi.bhop`, `src/arch/x86/apic/apic.bhop` | ACPI's tables; the local APIC and IO-APICs (x86) |
| `src/kernel/pages/pages.bhop` | the page cache's tree of a file's pages, with their changed bits: nothing in it but `mm.PAGE` and `mm.DIRECT` |
| `user/`, `src/fbbunny.bhop`, `src/wlbunny.bhop` | the programs it runs (`bsh.bhop` is the shell), and `build.sh` for them; `fbbunny.bhop` and `wlbunny.bhop` are in `src/` to import `demos/hop` and `demos/gfx` |
| `os-run.sh`, `os-desktop.sh`, `tests/` | run it (or straight into the desktop), test it (`tests/os-test.sh` runs every test; the keyboard too, through QEMU's `sendkey`), picture it (`tests/os-screenshot.py`) |
| `tools/` | `png2bgra.bhop`, the splash screen's logo for the kernel (by `build.sh`, here and on the OS); `pngscale.py`, the panel's icon |
| `src/drivers/vga/vga.bhop` | what the kernels share: mode 13h and text mode, serial, timing, `volatile_store` to the screen, the command line and the recording handshake |
| `tools/run.sh` | QEMU (KVM if it can) with serial on stdout and `isa-debug-exit`; status 33 is success. `ARCH=arm64`: QEMU's Raspberry Pi 4B, ending through semihosting, 33 too |
| `tools/build-qemu.sh` | QEMU 11.1.3 for AArch64, pinned, into `build/qemu`: `raspi4b` needs 9.0 or later |
| `tools/screenshot.py`, `tools/record.py` | a PNG of the screen, or a GIF of one loop, through QEMU's monitor |

Requires `qemu-system-x86_64`, GCC, binutils and a `bhopc` built from
https://github.com/bhop-lang/bhop with bhop-lang/bhop#15 (`volatile_store`,
which every kernel's `vga` module uses), tested at commit da3cb9c with #15
on top. Older compilers miscompile the OS kernel (bhop-lang/bhop#26, below).
The AArch64 build also needs clang, `llvm-objcopy-18`, zig 0.13.0 (from
`uvx`, for its lld), and a bhopc that picks a module's `_aarch64` files by
`--target` rather than by the host (branch `target-sources`; see
[docs/arm64.md](docs/arm64.md)).
`BHOPC` selects
the compiler, by default `bhopc` on `PATH`:

```
BHOPC=path/to/bhop/bootstrap/build/bhopc ./build.sh && tools/run.sh
```

### The display: DRM

`src/drivers/bochs/` drives QEMU's standard VGA, the Bochs display (PCI 1234:1111),
through its memory regions only (no port I/O): its video memory in BAR 0,
its mode registers in BAR 2. The kernel offers it as `/dev/dri/card0`
with the DRM ioctls libdrm and Weston use: the card's resources, one
connector (with modes from 800x600 to 1280x800) and encoder, one CRTC and
its primary plane (with its `type` property, as universal planes need),
dumb buffers in video memory (outside the first 256 KiB, where VGA keeps
the text screen) mapped into programs, framebuffers of them (`ADDFB`,
`ADDFB2`), `SETCRTC`, and page flips: a flip is three register writes, the
offset of what shows, and its event comes on the descriptor at the next
vertical blank, 60 a second by the clock. No atomic mode setting, cursor
planes or gamma. When the last descriptor closes, the text screen comes
back as it was. `user/kms.c` sets a mode, flips for a second and holds a
test card.

libudev finds the card as udev would have it: the kernel makes, in
memory, the sysfs of the devices it has (`/sys/devices/...` with their
`uevent` files and attributes, the `/sys/class`, `/sys/bus` and
`/sys/dev` links) and udev's database in `/run/udev/data`. For that it
has symbolic links in memory, `O_PATH`, `readlinkat` on a descriptor,
`statx`, `/proc/self/fd/N`, and `statfs` saying procfs and sysfs.

### Input: evdev

`/dev/input/event0` is the keyboard, every one of them (the PS/2 one and
USB ones, as their keys come through the same scancodes), and
`/dev/input/event1` the PS/2 mouse (the i8042's second port, IRQ 12; an
IntelliMouse, so its wheel turns come as `REL_WHEEL`):
Linux's input event interface, `struct input_event` to read, with the
ioctls that say what a device has (`EVIOCGNAME`, `EVIOCGID`, `EVIOCGBIT`
and the like). While a program has the keyboard open its keys go to it
and not to the console. Their sysfs (`/sys/class/input`, `/sys/dev/char`)
and udev entries (`ID_INPUT_KEYBOARD`, `ID_INPUT_MOUSE`) are there for
libinput, which finds them as it would on Linux. `user/evtest.c` prints
what a device says it is and its events.

### Weston

`user/weston.sh` (after `user/build.sh`) adds Weston 13, the Wayland
compositor, to the tree: Ubuntu 24.04's packages, fetched by exact version
and checked by SHA-256, with the libraries they need copied from the build
machine (Ubuntu 24.04 too), the xkb files of a US keyboard, libinput's
device quirks and DejaVu fonts. To see it, boot with the screen in a
window (`./os-run.sh -display gtk`), and type into the console where
`os-run.sh` runs, in busybox's `ash`:

```
ash                            # first, from bsh: job control, $PATH for the launchers
weston-desktop &               # on the screen: its desktop shell, a terminal on its panel
weston-drm &                   # or its kiosk shell: one client, fullscreen
weston-headless &              # or with no screen: clients draw into memory
wl weston-simple-shm           # a client, on /run/user/0/wayland-0
wl wlbunny                     # the bunny, in a window of its own
```

Or boot straight into it: `./os-desktop.sh` (8 GiB, Firefox's disk as
`hda` if `user/firefox.sh` built it) is `os-run.sh` with
`INIT=/bin/desktop`, the kernel option `splash` and the screen in a
window. The kernel then shows, instead of the text screen, the logo
(`assets/oslogo.svg`, rasterized to `assets/oslogo.png`, built into the
kernel by `build.sh`) and a progress bar, which moves with the kernel's
steps and then creeps on. A program tells it more through `/dev/splash`:
`hold` keeps it over what a compositor shows (which draws meanwhile, its
flips completing), `NNN text` moves the bar to NNN per mille and says
what happens, `done` lets go. `/bin/desktop` holds it until Firefox's
startup checkpoints say its window is restored, so that the splash gives
way to Firefox, ready. Unheld, it ends when Weston shows its first frame
(or a shell reads the console, if no compositor comes; the text went on
underneath, and to the serial port). `/bin/desktop` writes Weston's configuration:
the logo on the background, and on the panel a terminal, Firefox (when
its disk is there; it starts too) and the BunnyHopper demo, `wlbunny`.
zsh is on the console.

![The splash screen while the system starts](docs/os-splash.png)

Click into QEMU's window to give the OS the mouse (Ctrl+Alt+G takes it
back), then the panel's terminal icon for `weston-terminal`. Weston's
keyboard is a US one whatever `KEYMAP` says (that is the console's), and
there are no Compose files: the warnings about them are harmless. `kill
%1` in the console stops Weston, and the text screen comes back.

#### wlbunny: the bunny as a Wayland client

`wlbunny.bhop` is `fbbunny` in a window: `src/demos/hop/hop.bhop` renders each frame
as before, and `src/demos/wayland/wayland.bhop`, a Wayland library in BunnyHopper,
shows it. The library speaks the wire protocol itself, with no libwayland:
it connects to `$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY`, puts requests together
and sends them with `sendmsg` (a descriptor, such as a `wl_shm` pool's
memfd, goes alongside in `SCM_RIGHTS`), and reads events back one at a time
with `recvmsg`, keeping the descriptors that come with them (a keyboard's
keymap). It has the requests of the core protocol and xdg-shell that a
client drawing into shared memory needs (`create_surface`, `create_pool`,
`create_buffer`, `attach`, `damage_buffer`, `frame`, `commit`,
`get_xdg_surface`, `get_toplevel`, `set_title`, `ack_configure`, `pong`,
`get_pointer`, `get_keyboard`, ...), the event opcodes, `globals()`, which
binds `wl_compositor`, `wl_shm`, `xdg_wm_base` and `wl_seat` in one
roundtrip, and `shm_file()` for the shared memory.

`wlbunny` draws a frame each time Weston's frame callback says it is time,
about 60 a second, into one of two buffers in one pool. Weston, like GNOME,
leaves decorations to its clients (there GTK, Qt's plugins and libdecor
draw them), so `wlbunny` draws its own: a title bar with minimize, maximize
and close buttons that light up under the pointer, a border to resize the
window by (`xdg_toplevel.resize`), and the pointer's arrow
(`wl_pointer.set_cursor`). The 320x200 picture is scaled to whatever size
the window gets, black bars keeping its shape. Dragging the title bar moves
the window, a double click on it maximizes it, F11 makes it fullscreen; Esc
or q, or the close button, ends it, and `wlbunny SECONDS` stops after that
long and prints its frame count. The library reuses object ids the
compositor has deleted, as libwayland does, so Weston's table of them stays
small however long it runs.

![wlbunny: the bunny in its own decorated window under Weston's desktop shell](docs/os-wlbunny.png)

`tests/os-weston-test.sh` counts the frames `weston-simple-shm` gets through
headless Weston in three seconds (about 110), and the ones `wlbunny` draws,
checks that Weston quits on
`SIGTERM` (through its `signalfd`) and that every page comes back; then
runs it on the screen and checks the screenshot, and gives
`weston-clickdot` a click and two keys through QEMU's PS/2 mouse and
keyboard: libinput has them from `/dev/input`, Weston passes them on.
Last the desktop shell: a click on its panel's launcher starts
`weston-terminal` (`ash` in a pseudo-terminal, DejaVu Sans Mono through
fontconfig), and a command typed into it runs. It is skipped when the
tree has no Weston.

### Firefox

Mozilla's Firefox 161 (the release tarball, unmodified) runs on Weston,
and headless. `user/firefox.sh` makes `build/firefox.img`, an ext2 disk
of 408 MiB: the tarball (pinned and checked), the libraries it needs that
the boot tree lacks (GTK 3 and the rest, 37 of them, from this machine,
Ubuntu 24.04 as the tree), and what GTK reads at run time (compiled
GSettings schemas, cursors, gdk-pixbuf's loaders, the MIME database),
with `run-firefox` and a test page. It needs 2 GiB, and more makes it
happier:

```
./os-desktop.sh
```

boots straight into the desktop (see [Weston](#weston)) with Firefox in
it, and on its panel to start again. By hand:

```
DISK=build/firefox.img MEM=8G ./os-run.sh
/$ ash
~ # mount -t ext2 -o ro /dev/hda /mnt
~ # weston-desktop &
~ # /mnt/run-firefox file:///mnt/test.html < /dev/null &
```

Media with sound plays through PulseAudio, onto the sound card (see
[Sound](#sound)); `run-firefox` starts Firefox with
`media.cubeb.force_null_context` when PulseAudio isn't running, so that
media plays on the system clock instead (else a video with sound stops
after its first seconds, waiting for an audio stream). Video plays, at
low resolutions best: the kernel runs on one CPU, which decodes the
video, renders the page and composites the screen, all in software.

![Firefox 161 under Weston's desktop shell, a page with JavaScript](docs/os-firefox.png)

`/mnt/run-firefox --headless --screenshot /tmp/shot.png file:///mnt/test.html`
renders without a compositor ([its picture](docs/os-firefox-headless.png)).
`run-firefox` switches off what a desktop would have and this kernel
hasn't: the sandbox (seccomp and namespaces), the crash reporter, and
updates; its `user.js` skips the first-run pages and keeps to one process
for web content and none for the network. It loads pages from a web
server on the host too, at `http://10.0.2.2:PORT/`. Its `user.js` turns
off what would call the outside world: connectivity and captive-portal
checks, DNS over HTTPS, prefetching, Safe Browsing, remote settings,
push, add-on and region lookups, and GMP downloads.

![Firefox 161 on BunnyHopper OS, a page from the host over TCP](docs/os-firefox-net.png)

Firefox runs as seven processes, sharing `libxul.so`'s
126 MiB of code, in about 700 MiB. Headless, it renders the page and
exits in 6 seconds from a fresh boot, and in 3 the next time, its files
in the page cache.

What Firefox needed of the kernel:

- a `/proc` of processes, made as it is looked up: `/proc/self` and
  `/proc/thread-self` links, and under `/proc/PID` the links `exe`, `cwd`
  and `root`, `maps` (with the files mapped), `stat`, `statm`, `status`,
  `comm`, `cmdline`, `mounts` and `mountinfo`, `fd/` and `task/`; and
  `meminfo`, `cpuinfo`, `stat`, `uptime`, `loadavg` and `version`.
  Opening `/proc/self/fd/N` opens what descriptor N has, a memfd too, as
  Linux does;
- memfd seals (`F_ADD_SEALS`, `F_GET_SEALS`), kept and enforced: Firefox
  seals its shared memory before it sends it, and its children check;
- `arch_prctl(ARCH_SET_GS)`, the GS base of each thread kept as its FS
  base is: the libraries Firefox compiles to WebAssembly and back to x86
  (RLBox, wasm2c) reach their memory through it;
- `FIONREAD` on sockets and pipes (Firefox's Wayland proxy),
  `pwrite64`, `preadv`, `pwritev`, `sysinfo`, `fadvise64` and the
  scheduling and I/O priority queries;
- copy-on-write `fork`, pages of zeros made when touched, and libraries'
  pages read in when touched and shared: before them, its forks copied
  every page and ran out of memory;
- a page cache that keeps a file's pages after it is closed, and reads
  ahead: before it, each of its processes read `libxul.so` from the disk
  again, a page at a time, and starting took a minute;
- higher limits: 512 tasks, 1024 descriptors a process, 8192 open files,
  4096 file names, 512 sockets, 256 pipes, address spaces and epolls.

On the way it turned up a kernel bug: loading a program from a disk waits
for the disk, and the task came back from the wait to the old program's
page tables, so the rest of the program went into the old address space.
Now `CR0.WP` is on (a kernel write to a read-only page faults too, which
copy-on-write needs) and the page tables being loaded are the task's own
until it's done.

## What it relies on, and what's missing

- `bhopc build --emit-obj <file.o>` exists but isn't in the usage text or the
  docs. The object refers to a handful of runtime functions: `bhop_panic`,
  `bhop_export_enter`/`leave` (around every `@export` call), formatting, and,
  because every function of an imported module is in the object whether
  used or not, the allocator and string buffers. `src/arch/x86/shims.c` stubs them all.
- No inline assembly: every privileged instruction is a C function.
- `volatile_load` and `volatile_store` are new in bhop-lang/bhop#15.
  `kernel.bhop` still writes the text screen with ordinary stores, which
  survive because the native backend doesn't remove them, not because
  anything guarantees it; the demo uses `volatile_store`.
- No freestanding target, no way to replace the allocator, no sections or
  interrupt-handler functions. CPU exceptions and interrupts reach
  BunnyHopper through `src/arch/x86/os.S`, which saves the registers, SSE included,
  since generated code uses them. In the OS kernel interrupts are on only
  in user mode and while idle; the other kernels keep them off.
- Codegen assumptions (red zone, SSE use, code model) are unchecked. Linking
  at `-2 GiB` works because the native backend's code is RIP-relative or
  uses 64-bit absolute relocations.
- Globals are module-level `var`s, each access in `unsafe`; slices can only
  be parameters, so the kernel passes `raw_slice(...)` straight to the
  function that uses it.
- The native backend loses a quotient used as `raw_slice`'s length
  (`raw_slice(p, n / 8)` gets a garbage length at `--opt=1` and above; the C
  backend and `--opt=debug` are right; bhop-lang/bhop#17). `mm.zero` uses
  `n >> 3` instead. Up to 32fd4d3 it also passed one register as both
  slices' pointers in `normalize(base, raw_slice(...), mut buf)` in
  `user_new_path`, at `--opt=2` and above (bhop-lang/bhop#26, fixed by
  da3cb9c), so new files got garbage paths.

`kernel/core` is still one module of 12 000 lines, due a split into
layers: see [docs/todo.md](docs/todo.md).

## Related

- bhop-lang/bhop#13: freestanding builds, what's missing.
- bhop-lang/bhop#14: draft spec for GCC-style inline assembly.
- bhop-lang/bhop#15: `volatile_load` and `volatile_store`.
- bhop-lang/bhop#17: the `raw_slice` length miscompile.
- bhop-lang/bhop#26: the two-slices-one-register miscompile, with a reduced
  test case.
- `pkg/digest` is a copy of bhop-lang/bhop#10, under BunnyHopper's license
  (`pkg/digest/README.md`).
