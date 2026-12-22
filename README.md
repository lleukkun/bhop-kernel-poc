# BunnyHopper OS

An operating system kernel written in
[BunnyHopper](https://github.com/bhop-lang/bhop) that runs unmodified
Linux programs, on a 64-bit PC and on a Raspberry Pi 4 (AArch64). It runs
zsh and BusyBox, the Weston Wayland compositor, PulseAudio and Firefox,
on its own drivers, file systems, TCP/IP stack and scheduler, and builds
its own kernel, byte for byte as the host does.

The kernel is about 26 000 lines of BunnyHopper. Besides that there are
about 900 lines of assembly (boot, entry points, task switch) and 400 of
C: one-line wrappers for instructions BunnyHopper can't express, and the
few runtime functions a freestanding program needs (`memcpy`, a panic
handler). The programs it runs are not ported: zsh and BusyBox come from
Ubuntu, Weston and PulseAudio from Ubuntu's packages, Firefox is
Mozilla's release tarball.

![Firefox 161 on BunnyHopper OS, a page from the host over TCP](docs/os-firefox-net.png)

It is a proof of concept: it runs in QEMU, on one CPU, and has not been
hardened. [docs/history.md](docs/history.md) has how it came about.

## Contents

- [Quick start](#quick-start)
- [Running it](#running-it)
- [The kernel](#the-kernel)
- [Devices](#devices)
- [The desktop: Weston and Firefox](#the-desktop-weston-and-firefox)
- [Building on the OS](#building-on-the-os)
- [Raspberry Pi 4](#raspberry-pi-4)
- [The small kernels and the demos](#the-small-kernels-and-the-demos)
- [Source layout](#source-layout)
- [Requirements](#requirements)
- [Tests](#tests)
- [Limits](#limits)

## Quick start

```
BHOPC=path/to/bhopc                # see Requirements
KERNEL=os BHOPC=$BHOPC ./build.sh  # build/os.bin
BHOPC=$BHOPC user/build.sh         # the file tree, build/root
user/weston.sh                     # Weston, into the tree
user/pulse.sh                      # PulseAudio, into the tree
user/firefox.sh                    # Firefox's disk, build/firefox.img
user/toolchain.sh                  # the compiler's disk, build/toolchain.img (optional)
./os-desktop.sh                    # boot into the desktop, in a window
```

`os-desktop.sh` boots with 8 GiB behind a splash screen into Weston, with
Firefox open and sound through the host's PulseAudio. Click into QEMU's
window to give the OS the mouse; Ctrl+Alt+G takes it back. zsh is on the
console, the terminal `os-desktop.sh` runs in.

![The splash screen while the system starts](docs/os-splash.png)

For a console only:

```
./os-run.sh                        # bsh on this terminal; exit, then halt, to stop
INIT=/bin/zsh ./os-run.sh          # zsh instead
KEYMAP=fi ./os-run.sh -display gtk # the screen in a window, a Finnish keyboard
```

## Running it

`os-run.sh` boots `build/os.bin` in QEMU with the file tree `build/root`
as Multiboot modules (each file with its path after its name) and the
console on the terminal. `os-desktop.sh` is `os-run.sh` with
`INIT=/bin/desktop`, `KARGS=splash`, 8 GiB, sound, the screen in a
window, and Firefox's and the compiler's disks if they are built. Both
are set through the environment; extra arguments go to QEMU.

| Variable | Meaning |
|---|---|
| `INIT=/bin/zsh` | the first program (kernel option `init=`); `/bin/sh`, which is `bsh`, by default |
| `KEYMAP=fi` | the console's keymap, `us` or `fi` (kernel option `keymap=`) |
| `KARGS=...` | more kernel options: `splash`, `noioapic`, `noidedma` |
| `MEM=8G` | RAM; 512 MiB by default |
| `DISK=FILE`, `DISK2`..`DISK4` | IDE disks, `/dev/hda` to `/dev/hdd` (any QEMU drive, `blkdebug:CONFIG:IMAGE` too) |
| `SATA=FILE`, `SATA2` | disks on an AHCI controller, `/dev/sda`, `/dev/sdb` |
| `USB=1` | an xHCI controller with a USB keyboard |
| `USBDISK=FILE`, `USBBS=4096` | a USB stick, optionally with 4 KiB sectors |
| `NIC=e1000e` | the network card: `e1000e` (default), `e1000` or `none` |
| `HOSTFWD=tcp:127.0.0.1:8080-:80` | a host port forwarded to the guest |
| `AUDIO=pa` | an HD audio card played through QEMU's backend of that name (`pipewire`, `wav,path=FILE`); `os-desktop.sh` sets `pa`, `AUDIO=none` for none |
| `OSBIN=FILE` | another kernel than `build/os.bin` |
| `ACCEL=tcg` | no KVM |

The network is QEMU's user network: the guest is 10.0.2.15 by DHCP, the
host 10.0.2.2.

**The kernel monitor.** When the first program exits, the console goes
to the kernel's monitor: a program's path runs it, and `files`, `mem`
(every page accounted for), `disks` (disks, queues and interrupt counts),
`net` (addresses, rings, sockets), `keymap us|fi`, `strace PROGRAM ARGS`
and `halt`. Ctrl-T on the console prints every thread, what it waits for
and who holds the kernel lock, as Linux's SysRq-t does.

## The kernel

`src/os.bhop` is the kernel's root and `src/kernel/core/` the kernel;
`core_x86_64.bhop` and `core_aarch64.bhop` hold what differs between the
two architectures. It boots into `/bin/sh`, `bsh`, a shell written in
BunnyHopper (`user/bsh.bhop`).

### Programs

- Static musl programs, and dynamically linked glibc ones through the
  real `ld-linux-x86-64.so.2`; `ld.so` also runs directly (`--list` is
  `ldd`).
- BunnyHopper programs built by `bhopc build`, runtime and all. `bsh`
  starts programs with glibc's `posix_spawnp`, runs pipelines and
  background jobs (`jobs`, `wait`, `kill %N`).
- About 130 Linux system calls, through `syscall`/`sysretq` (and `iretq`
  where every register must be restored). On AArch64 the system calls are
  translated to the x86-64 numbers the core dispatches on.
- `src/kernel/elf/`: the ELF loader (`PT_LOAD`, `PT_INTERP`,
  position-independent files) and the initial stack with argv, envp and
  the auxiliary vector. `execve` runs a `#!` script with its interpreter.

### Processes, threads and scheduling

- `fork` with copy-on-write pages, `vfork`, `clone`, `execve`, `wait4`,
  `waitid`, `kill`.
- Threads: `clone` with `CLONE_VM`, `CLONE_THREAD`, `CLONE_SETTLS`,
  `CLONE_CHILD_CLEARTID` and the rest `pthread_create` asks for; futexes
  with timeouts. Descriptor tables and open files are shared and counted
  as Linux does (`dup`, `dup2`, `O_CLOEXEC`).
- Each task has its own kernel stack. Tasks take turns round-robin, after
  the scheduler of [zsos](https://github.com/ztane/zsos): the timer ticks
  at 1000 Hz and ends a time slice every 10 ms. A task waiting for a
  child, a key, a disk or the clock blocks until it comes, and the CPU
  halts when nothing is ready.
- A thread that lowers its nice (`setpriority`, as PulseAudio does) runs
  first when it is ready, from the next tick, on a budget of half the CPU
  at most. The rest keep their turns; the one it cut short goes on first.
- The kernel itself is never preempted: it runs with interrupts off, and
  a task in the kernel holds one lock from its system call until it goes
  back to its program. It gives the lock up when it blocks for anything
  but its own disk, so that a task waiting for its disk in the middle of
  a file system operation keeps others out of it. Interrupts are taken in
  user mode and while idle.
- CPU time is counted per thread in nanoseconds, user and system, as
  Linux counts it; a process's time includes its ended threads' and its
  waited-for children's. `getrusage`, `times`, `wait4`, `waitid`, the
  CPU-time clocks and `/proc/PID/stat` report it, so zsh's `time` works.
- Limits: 512 tasks, 1024 descriptors a process, 8192 open files, 4096
  file names, 512 sockets, 256 pipes, address spaces and epolls.

### Memory

`src/kernel/mm/` has a buddy allocator for physical memory and four-level
page tables.

- Every physical page has an entry in one contiguous frame table: whether
  it is RAM, whether it starts a free block and of what order, and how
  many own it. A page shared by mappings, or by a file and a mapping, is
  freed with its last owner.
- Each process has its own address space. Anonymous memory is made a
  page of zeros at its first touch. A private file mapping is read in as
  it is touched, mapping the page cache's pages (copy-on-write when
  writable), so processes mapping one library share its pages. Stacks
  grow on demand.
- All RAM is in the direct map, in 2 MiB pages. Memory below 4 GiB and
  above it are two zones: allocations take memory above first, keeping
  memory below for devices that reach only 32-bit addresses
  (`mm.alloc_dma32`).
- The free lists' links are in the frame table and RAM is handed over in
  4 MiB blocks, so free memory is never written: a virtual machine's host
  backs it only when it is used, and the kernel reaches its shell as fast
  with 8 GiB as with 512 MiB.

### Files

- The boot file tree comes from the Multiboot modules (QEMU's `-initrd`),
  each given its path and its links' paths. It lives in memory and can be
  written: files and directories can be created, truncated, appended to,
  renamed and removed, and a removed file lives until it is closed.
- A file's bytes are pages of a page cache (`src/kernel/pages/`, a
  two-level tree: up to 1 GiB a file); holes take none. A module's bytes
  are read where they were loaded until a page of them is written.
- Pages of disk files are read on first use with up to 32 pages of
  read-ahead, and stay when the file is closed. When free memory falls
  below a sixteenth, pages that are unchanged and unmapped go, least
  recently used first (a clock over used bits), until twice that is free.
  One file bigger than memory can be read through. Changed pages go back
  at the last close, `fsync`, `sync` and `umount`. `Cached` in
  `/proc/meminfo` counts them.
- `/dev`: `console`, `null`, `zero`, `urandom`, `fb0`, `tty`, `ptmx` and
  `pts/N`, `dsp`, `dri/card0`, `input/event0` and `event1`, the disks and
  partitions, `splash`.
- `/proc` is made as it is looked up: `/proc/self`, `/proc/thread-self`,
  and under `/proc/PID` the links `exe`, `cwd`, `root`, and `maps`,
  `stat`, `statm`, `status`, `comm`, `cmdline`, `mounts`, `mountinfo`,
  `fd/` and `task/`; `meminfo`, `cpuinfo`, `stat`, `uptime`, `loadavg`,
  `version`, `mounts`; and `/proc/tasks`, every thread with what it waits
  for, its last system call and its name. Opening `/proc/self/fd/N` opens
  what descriptor N has, as Linux does.
- `/sys` and udev's database (`/run/udev/data`) are made in memory for
  the devices the kernel has, so that libudev and libinput find them as on
  Linux.
- Symbolic links, `O_PATH`, `readlinkat`, `statx`, `statfs`.

### Disks and ext2

`src/kernel/ext2/` reads and writes ext2 (revisions 0 and 1, 1 to 4 KiB
blocks, single to triple indirect blocks; `filetype`, `sparse_super`,
`large_file`; an indexed directory is read as the plain one it also is,
and loses its index when written to) on any block device:

```
mount -t ext2 /dev/hda /mnt        # -o ro for read-only
```

Everything then works there as in memory, programs and `mmap` included:
`mkdir`, `rm`, `mv` (across file systems too), `ln`, `ln -s`, `chmod`,
`chown`, `touch`, `truncate`, `df`, `sync`. `umount` and `halt` write
everything and mark the file system clean. Metadata goes through a cache
of 64 blocks written back after every system call; file data moves
between the disk and the page cache directly. A failed write leaves the
file its old length and blocks, its pages still changed, and `fsync`
reports it. File times come from the CMOS clock.

`src/drivers/blk/` is the block layer: MBR and GPT partitions, and disks
with 512-byte or 4 KiB sectors (it counts in 512-byte sectors above and
in the disk's own blocks below, through a buffer for what isn't on whole
blocks). Reading and writing a disk device goes through a buffer of up to
1 MiB.

### Pipes, sockets and waiting

- Pipes (`pipe2`, blocking or `O_NONBLOCK`, `SIGPIPE`).
- `poll`, `ppoll`, `select`, `pselect6`, `epoll` (level- and
  edge-triggered, `EPOLLONESHOT`, nested), `pidfd_open`, `eventfd`,
  `timerfd`, `signalfd`.
- Unix stream sockets (`socketpair`, `bind` to a path, `listen`,
  `connect`, `accept4`), with descriptors passed in `SCM_RIGHTS` and the
  peer's pid in `SO_PEERCRED`.
- `memfd_create` with seals (`F_ADD_SEALS`, kept and enforced),
  `fallocate`, `MAP_SHARED`, `mremap`.
- Internet sockets: see [the network](#the-network-tcpip).

### Signals, terminals and job control

- Signals as Linux has them: actions per process, masks per thread,
  handlers on the program's stack in an `rt_sigframe` with every register
  and the FPU state, `SA_RESTART` or `EINTR`, `SA_NODEFER`,
  `SA_RESETHAND`, `sigsuspend`. Faults go to a handler or end the program
  with the signal Linux would send.
- Stop signals stop every thread of a process until `SIGCONT`; `wait4`
  and `waitid` report it (`WUNTRACED`, `WCONTINUED`). Process groups and
  sessions, a controlling terminal, `TIOCSPGRP`: job control.
- The console and each pseudo-terminal have a line discipline: termios
  kept and obeyed (canonical lines with erase, kill and word erase, or raw
  with `VMIN`/`VTIME`; echo; Ctrl-C, Ctrl-\ and Ctrl-Z to the foreground
  process group), window sizes with `SIGWINCH`, hang-ups.
- `/dev/ptmx` and `/dev/pts/N` (`TIOCGPTN`, `TIOCSPTLCK`, `TIOCGPTPEER`),
  so `openpty` and `forkpty` work.
- The screen is a terminal as `TERM=linux` describes: UTF-8 shown in
  code page 437 and the Linux console's escape sequences. The keyboard is
  the PS/2 one, USB ones and the serial port, with US and Finnish keymaps,
  AltGr, dead keys and Caps Lock.

### zsh

The file tree has the build machine's zsh, with its libraries, modules
and terminfo entry, and BusyBox for the usual commands (its applets are
links). zsh runs interactively, on the serial port or the screen: its
line editor, colours, history, Tab completion, job control, pipelines,
redirection, scripts, `vi` and `less`.

![zsh: colours, a script with #!, files in /tmp, a background job](docs/os-zsh-session.png)

## Devices

### Interrupts

`src/arch/x86/apic/` enables the local APIC and, from ACPI's MADT
(`src/kernel/acpi/`), the IO-APIC; without one, or with `noioapic`, the
8259 comes through the local APIC. `pci.enable_msi` sets up MSI and
MSI-X. Disk requests sleep (`io_sleep`) until their interrupt wakes them,
and other tasks run meanwhile; a driver whose device has no interrupt
polls.

### PCI

`src/drivers/pci/` finds the PCI devices, through bridges too, and sizes
their memory regions; `mm.map_device` maps a device's registers uncached
where the direct map would have them.

### IDE and SATA

- `src/drivers/blk/`: the disks on the two IDE channels, `/dev/hda` to
  `/dev/hdd`, by bus-master DMA (up to 64 KiB a command, IRQ 14 and 15)
  or, without it or with `noidedma`, by PIO. Bus-master DMA takes 32-bit
  addresses, so memory above 4 GiB goes through a 128 KiB bounce buffer.
- `src/drivers/ahci/`: SATA disks on an AHCI controller, `/dev/sda`, ...,
  by DMA with 64-bit addresses. A disk with NCQ gets a large request as
  several queued commands at once (`dd bs=1M` is 16 of them).

### USB

`src/drivers/usb/` drives an xHCI controller (`usb_x86_64.bhop`) or, on
the Pi, the DWC2 (`usb_aarch64.bhop`); `usb.bhop` above them is shared.
Devices can be plugged in and pulled out while it runs: a kernel task
attaches and detaches them, and a pulled stick's requests fail with EIO
until it is unmounted.

- keyboards (up to four) and mice (up to two), in the HID boot protocol;
- hubs, their ports named like `1.2`;
- mass storage (bulk-only, SCSI), `/dev/sdX` with partitions, 4 KiB
  sectors too;
- Ethernet adapters (CDC ECM): the network card when there is no e1000;
- speakers (USB Audio Class), on the DWC2 only.

### The network: TCP/IP

`src/drivers/e1000/` drives Intel's 8254x and 82574L cards (QEMU's
`e1000` and `e1000e`): 128 receive and 128 transmit descriptors,
interrupts by MSI or by the PCI pin, polling without either.
`src/kernel/net/` is the IPv4 stack:

- ARP; ICMP echo and port unreachable (a UDP send to a closed port gets
  `ECONNREFUSED`);
- UDP and TCP: MSS, 64 KiB rings, retransmission by RFC 6298's RTT
  estimate, go-back-N after a timeout or three duplicate ACKs, zero-window
  probes, `TIME_WAIT`, backlogs up to 128;
- loopback, `127.0.0.0/8` and the stack's own address;
- a DHCP client, which writes `/etc/resolv.conf`;
- netlink's routing family, enough for glibc's `getaddrinfo`,
  `getifaddrs` and Firefox: links, addresses and routes, read-only.

Sockets have `connect` (non-blocking too), `bind`, `listen`, `accept4`,
`shutdown`, the `send`/`recv` family with `sendmmsg` and `recvmmsg`,
`MSG_PEEK`, `MSG_WAITALL`, `MSG_TRUNC`, `MSG_NOSIGNAL`, `getsockopt`,
`FIONREAD` and `FIONBIO`. The tree has BusyBox's `wget`, `nc`, `httpd`,
`nslookup` and `telnet`. There is no IPv6, no fragment reassembly, no
congestion control, and no window scaling, SACK or timestamps.

### Sound

`src/drivers/hda/` drives an Intel HD audio card: it finds the codec's
path from a converter to an output pin (speaker, line out, headphones),
unmutes it, and plays from a ring of 16 periods of 4 KiB, zeroing behind
what has played, so a writer that falls behind leaves silence. On the Pi,
a USB speaker takes its place.

Programs see it as `/dev/dsp`, OSS: blocking or `EAGAIN` writes, `poll`,
and the `SNDCTL_DSP_*` calls for rate (8 to 192 kHz), channels,
fragments and queue state; 16-bit samples. `tone [HZ [SECONDS [RATE
[CHANNELS]]]]` plays a sine wave. `user/pulse.sh` adds PulseAudio 16.1
(Ubuntu's, pinned) with `pactl` and `pacat`; its `module-oss` plays to
`/dev/dsp`, and Firefox plays to PulseAudio.

### The display

- `/dev/fb0`: the Linux framebuffer over VGA mode 13h (320x200, 256
  colours), with `mmap` and the fbdev ioctls. The text screen comes back
  when the program ends.
- `/dev/dri/card0`: DRM on QEMU's standard VGA (the Bochs display), with
  the ioctls libdrm and Weston use: resources, one connector (800x600 to
  1280x800), encoder, CRTC and primary plane, dumb buffers in video memory
  mapped into programs, `ADDFB`, `ADDFB2`, `SETCRTC`, and page flips with
  their events at the next vertical blank. No atomic mode setting, cursor
  planes or gamma. On the Pi, the firmware's framebuffer.
- The splash screen (kernel option `splash`): the logo and a progress bar
  instead of the text screen. A program drives it through `/dev/splash`:
  `hold` keeps it over a compositor, `NNN text` moves the bar, `done` lets
  go.

### Input

`/dev/input/event0` is every keyboard and `/dev/input/event1` the PS/2
mouse (an IntelliMouse, with a wheel) and USB mice: Linux's evdev
interface, with the ioctls that describe a device. While a program has
the keyboard open, its keys go to it and not to the console.

## The desktop: Weston and Firefox

### Weston

`user/weston.sh` adds Weston 13 to the tree: Ubuntu 24.04's packages,
fetched by exact version and checked by SHA-256, with the libraries they
need, a US keyboard's xkb files, libinput's quirks and DejaVu fonts.
`os-desktop.sh` starts it with the desktop shell. By hand, in BusyBox's
`ash`:

```
weston-desktop &               # its desktop shell, a terminal on its panel
weston-drm &                   # or its kiosk shell: one client, fullscreen
weston-headless &              # or with no screen: clients draw into memory
wl weston-simple-shm           # a client, on /run/user/0/wayland-0
wl wlbunny                     # the bunny, in a window of its own
```

Weston's keyboard is a US one whatever `KEYMAP` says. `kill %1` stops it
and the text screen comes back.

### wlbunny

`src/wlbunny.bhop` is a Wayland client in BunnyHopper, on
`src/demos/wayland/`, a Wayland library that speaks the wire protocol
itself, without libwayland: requests by `sendmsg` with descriptors in
`SCM_RIGHTS`, events by `recvmsg`, the core protocol and xdg-shell as a
shared-memory client needs them. It draws the hopping bunny at the
compositor's frame rate, and its own decorations: a title bar with
buttons, borders to resize by, the pointer. F11 is fullscreen, Esc or q
ends it, `wlbunny SECONDS` stops after that long.

![wlbunny: the bunny in its own decorated window under Weston's desktop shell](docs/os-wlbunny.png)

### Firefox

`user/firefox.sh` makes `build/firefox.img`, an ext2 disk with Mozilla's
Firefox 161 release tarball (pinned and checked), the libraries it needs
that the tree lacks (GTK 3 and the rest), what GTK reads at run time, a
`run-firefox` launcher and a test page. It needs 2 GiB of RAM; more is
better.

```
./os-desktop.sh                                      # in the desktop, and on its panel
```

or by hand:

```
DISK=build/firefox.img MEM=8G ./os-run.sh
/$ ash
~ # mount -t ext2 -o ro /dev/hda /mnt
~ # weston-desktop &
~ # /mnt/run-firefox file:///mnt/test.html < /dev/null &
~ # /mnt/run-firefox --headless --screenshot /tmp/shot.png file:///mnt/test.html
```

`run-firefox` switches off what this kernel doesn't have (the sandbox's
seccomp and namespaces), the crash reporter and updates. Its `user.js`
keeps web content to one process and turns off what would call the
outside world on its own: connectivity checks, DNS over HTTPS,
prefetching, Safe Browsing, remote settings, push, add-on and region
lookups, and GMP downloads. It
browses the web through QEMU's user network, and plays video with sound
through PulseAudio; without PulseAudio, media plays on the system clock.
Everything is decoded and composited in software on one CPU, so video
plays best at low resolutions.

Firefox runs as seven processes, sharing `libxul.so`'s 126 MiB of code,
in about 700 MiB. Headless, it renders a page and exits in 6 seconds from
a fresh boot, 3 the next time.

![Firefox 161 under Weston's desktop shell, a page with JavaScript](docs/os-firefox.png)

## Building on the OS

`user/toolchain.sh` makes `build/toolchain.img` (65 MiB): `bhopc`,
gcc's driver, `cc1`, `collect2`, `as`, `ld` and `objcopy` with their
libraries, the C start files and static libraries, and this project's
sources in `bunnyhopper/`. `os-desktop.sh` mounts it on `/opt/toolchain`,
which is on zsh's `PATH`:

```
DISK=build/toolchain.img INIT=/bin/zsh ./os-run.sh
/# mount -t ext2 -o ro /dev/hda /opt/toolchain
/# cd /tmp && bhopc build /opt/toolchain/hello.bhop -o hello && ./hello
hello from BunnyHopper, built on BunnyHopper OS
/# cp -r /opt/toolchain/bunnyhopper /tmp/b && cd /tmp/b && KERNEL=os ash ./build.sh
built build/os.bin
```

(`ash`, since `/bin/sh` is `bsh`.) The kernel builds in about 2 seconds
and is the same, byte for byte, as the host's build;
`tests/os-toolchain-test.sh` checks that and boots it.

## Raspberry Pi 4

The kernel builds for AArch64 and runs on QEMU's Raspberry Pi 4B with the
same drivers where the hardware is the same and its own where it isn't:
the GIC-400 and the generic timer, the PL011 UART, the firmware's
framebuffer, SD cards by DMA (`src/drivers/sdhci/`), USB on the DWC2
(keyboards, mice, hubs, sticks, a USB Ethernet adapter, a USB speaker).
glibc's programs, zsh, BunnyHopper's own programs, Weston, PulseAudio and
Firefox run on it, from Ubuntu's arm64 packages and Mozilla's aarch64
tarball, all pinned.

```
tools/build-qemu.sh                                     # QEMU 11.1.3, patched, into build/qemu
ARCH=arm64 user/build.sh                                # build/arm64/root
KERNEL=os ARCH=arm64 ./build.sh                         # build/arm64/os.elf and os8.img
KERNEL=os ARCH=arm64 tools/run.sh
```

QEMU's raspi4b has no PCIe, GENET Ethernet or sound of the Pi's own, and
`tools/build-qemu.sh`'s patches give it up to 8 GiB and the EMMC2's DMA,
as a real Pi 4 has.
[docs/arm64.md](docs/arm64.md) describes the port: the boot, the address
space, each driver, running on a real Pi, and what differs on a Pi 5.

## The small kernels and the demos

`src/kernel.bhop` is a minimal kernel for both architectures: it writes
to the serial port and the screen, counts primes and computes a SHA-256
with `pkg/digest`, and exits; an out-of-bounds write is caught and
reported as a kernel panic.

```
$ ./build.sh && tools/run.sh
Hello from BunnyHopper, in x86-64 long mode!
primes below 200000: 17984 (3967194 cycles)
sha256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
bye
$ ARCH=arm64 ./build.sh && ARCH=arm64 tools/run.sh
Hello from BunnyHopper, in AArch64 EL1!
on Raspberry Pi 4 (BCM2711, Cortex-A72)
...
```

`src/pi.bhop` (`KERNEL=pi ARCH=arm64`) is a bring-up kernel for the Pi:
the GIC, the timer and a static musl program at EL0, through the OS's
`kernel/mm` and `kernel/elf`.

Two demo kernels program the VGA card into mode 13h (320x200, 256
colours) through its registers and draw at 60 frames a second:

- `src/bunny.bhop`: a bunny hopping round a checkerboard under the stars,
  in software 3D: 19 ellipsoids, 7272 triangles, lit per vertex,
  z-buffered, Gouraud-shaded and dithered, with squash and stretch.
- `src/demo.bhop`: a plasma with palette cycling.

![A bunny hopping round a checkerboard, recorded in QEMU](docs/bunny.gif)

```
KERNEL=bunny ./build.sh
qemu-system-x86_64 -accel kvm -kernel build/bunny.bin      # in a window, until closed
KERNEL=bunny tools/record.py                               # build/bunny.gif, one exact loop
KERNEL=bunny FORMAT=mp4 RECORD_ARGS=fps60 tools/record.py  # build/bunny.mp4, needs ffmpeg
```

`tools/record.py` boots the kernel with `record`, which makes it run on
exact time and wait on the serial port for each screendump. The same
renderer runs in user mode as `fbbunny` (on `/dev/fb0`) and `wlbunny`
(on Weston).

## Source layout

| Path | What |
|---|---|
| `src/os.bhop`, `src/kernel/core/` | the OS kernel's root, and the kernel: `core.bhop`, with `core_x86_64.bhop` and `core_aarch64.bhop` for each architecture |
| `src/kernel/mm/`, `elf/`, `pages/` | physical memory and page tables; the ELF loader; the page cache's tree |
| `src/kernel/ext2/`, `net/`, `acpi/`, `clock/` | ext2; the IPv4 stack; ACPI's tables; the time since boot |
| `src/drivers/` | `blk` (IDE, partitions), `ahci`, `pci`, `usb`, `e1000`, `hda`, `sound`, `bochs`, `display`, `sdhci`, `vga` |
| `src/arch/x86/` | `boot.S` (Multiboot, long mode, the three maps of memory), `os.S` (entry points, task switch), `apic/`, `shims.c`, `linker.ld` |
| `src/arch/arm64/` | the Pi's `boot.S`, `os.S`, `gic/`, `mbox/` (the firmware's mailbox), `shims.c`, `linker.ld` |
| `src/arch/machine/`, `src/arch/runtime.c` | the small kernel's hardware for each architecture; the C runtime both share |
| `src/kernel.bhop`, `src/pi.bhop`, `src/bunny.bhop`, `src/demo.bhop` | the small kernels and the demos |
| `src/demos/` | the bunny's renderer (`hop`), drawing with a 5x7 font (`gfx`), the Wayland library (`wayland`) |
| `src/fbbunny.bhop`, `src/wlbunny.bhop`, `user/` | the programs the OS runs (`user/bsh.bhop` is the shell), and the scripts that build its tree and disks |
| `src/pkg/digest/` | SHA-2, SHA-3, MD5 and the rest: a copy of bhop-lang/bhop#10 |
| `build.sh` | builds `build/$KERNEL.bin` (x86) or `build/arm64/$KERNEL.elf` and `${KERNEL}8.img` (`ARCH=arm64`) |
| `os-run.sh`, `os-desktop.sh` | run the OS (above) |
| `tools/` | `run.sh` (the small kernels in QEMU), `screenshot.py`, `record.py`, `build-qemu.sh`, the Pi's package lock and fetchers, `png2bgra.bhop` (the splash logo) |
| `tests/` | the tests (below) |
| `docs/` | [arm64.md](docs/arm64.md), [todo.md](docs/todo.md), [history.md](docs/history.md), pictures and videos |

## Requirements

- `qemu-system-x86_64`, GCC and binutils (or `clang`, `lld`, and
  `llvm-objcopy` via `CC`, `LD`, and `OBJCOPY`).
- The standard `bhopc` compiler from https://github.com/bhop-lang/bhop
  (`main`, commit `3bd2c17` or later, or a nightly release), which includes
  freestanding targets (`--target=x86_64-none` and `--target=aarch64-none`),
  `volatile_load`/`volatile_store`, inline `asm` (with Linux cross-assembling
  and optional `BHOPC_AS` / `CC` override), target-based `_x86_64`/`_aarch64`
  file selection, and native cross-linking for non-host Linux targets
  (`--target=aarch64-linux`) — no custom compiler fork is needed. `BHOPC`
  selects it; `bhopc` on `PATH` by default.
- For the user programs: zig 0.13.0's C compiler (run through `uvx
  --from ziglang==0.13.0`, pinned) for musl, and the build machine's `cc`
  and glibc. The trees copy the build machine's libraries and expect
  Ubuntu 24.04.
- For AArch64: clang, `llvm-objcopy-18` (or `OBJCOPY=llvm-objcopy`), zig's
  lld (`ZIG=zig` or `uvx`), and QEMU from `tools/build-qemu.sh` (see
  [docs/arm64.md](docs/arm64.md)).

## Tests

Each test boots QEMU and checks a scripted session. `tests/os-test.sh`
runs its own session and then the PC's other tests and
`tests/arm64-test.sh`. Run the tests one at a time, not in parallel.

| Test | Checks |
|---|---|
| `tests/os-test.sh` | a session in bsh and the kernel monitor: programs, processes, files, pipes, sockets, signals, ptys, the network over loopback, memory returned; then the rest |
| `tests/os-zsh-test.sh` | an interactive zsh session over the serial port |
| `tests/os-keys-test.py` | typing on the PS/2 and USB keyboards, through QEMU's `sendkey` |
| `tests/os-mouse-test.sh` | the PS/2 mouse through evdev |
| `tests/os-ext2-test.sh` | four ext2 images (MBR, GPT, a failing write through `blkdebug`), checked with `e2fsck` and `debugfs` |
| `tests/os-sata-test.sh` | AHCI: files, raw megabytes, the NCQ queue |
| `tests/os-usb-test.sh` | a USB stick, checked with `e2fsck` |
| `tests/os-hotplug-test.py` | sticks and a keyboard plugged in and out through QEMU's monitor |
| `tests/os-net-test.sh` | TCP/IP both ways between the host and the guest, both cards |
| `tests/os-sound-test.sh` | tones, PulseAudio and a video in Firefox, recorded and checked for length, pitch and gaps |
| `tests/os-weston-test.sh` | Weston headless and on the screen, wlbunny, mouse and keys through libinput, the desktop shell's launcher |
| `tests/os-toolchain-test.sh` | the kernel built on the OS, the same as the host's, and booted |
| `tests/arm64-test.sh` | the Pi's kernels: the small ones, the OS with its devices |
| `tests/arm64-weston-test.sh` | Weston on the Pi |
| `tests/arm64-firefox-test.sh` | Firefox on the Pi, headless and in Weston, with sound |

`tests/os-screenshot.py` takes pictures of the OS's screen.

## Limits

- One CPU; the other cores are left parked.
- The kernels build with `bhopc`'s freestanding targets
  (`--target=x86_64-none --code-model=kernel` and `--target=aarch64-none`),
  which enforce `--no-red-zone`, `--no-simd` (except `demo` and `bunny`,
  which pass `--allow-simd`), dead-function pruning, and plain C-ABI
  `@export` symbols with no hosted runtime hooks. `src/arch/runtime.c`
  supplies only the freestanding panic hooks (`bhop_panic`,
  `bhop_panic_index`, `bhop_panic_slice`, `bhop_panic_str`) and standard
  memory routines (`memcpy`, `memmove`, `memset`, `memcmp`).
- Boot entry, exception/IRQ trampolines, and context switches stay in
  `boot.S` and `os.S`, saving all registers (including FP/SIMD) around
  `@export` BunnyHopper handlers; single-instruction CPU/MMU/timer register
  accesses in `arch/machine`, `kernel/clock`, `kernel/mm`, and `kernel/core`
  use inline `asm volatile`, while shared driver helpers remain in
  `shims.c`.
- The small kernel writes the VGA text screen with ordinary stores; the
  drivers use `volatile_load` and `volatile_store`.
- `kernel/core` is one module of about 13 000 lines, due a split into
  layers: see [docs/todo.md](docs/todo.md).

`pkg/digest` is a copy of bhop-lang/bhop#10, under BunnyHopper's license
(`src/pkg/digest/README.md`).
