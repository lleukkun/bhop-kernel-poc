# History

How BunnyHopper OS came about, from its commits. It was written with
Claude Code (Claude Opus 5.5), from a bare-metal "hello" on Saturday
evening, 12 December 2026, to a Raspberry Pi 4 running Firefox on
Tuesday morning. The times are the commits' own, Finnish time.

The kernel's ancestor is [zsos](https://github.com/ztane/zsos), a 32-bit
x86 kernel in C++ from 2004 to 2008. Its round-robin scheduler and its
frame table of physical pages were the models for this kernel's.

## Saturday 12 December: from bare metal to a shell

- **19:30** A bare-metal x86-64 kernel in BunnyHopper, `kernel.bhop`: a
  Multiboot stub enters long mode, and the kernel writes to the serial
  port and the VGA text screen, counts primes and computes SHA-256, with
  no OS, no libc and no BunnyHopper runtime. BunnyHopper had no inline
  assembly and no volatile memory access, so privileged instructions are
  C functions, and an out-of-bounds write panics through the language's
  own bounds check. Drafts for both went upstream: bhop-lang/bhop#14
  (inline assembly) and #15 (`volatile_load`, `volatile_store`).
- **20:17** The mode 13h demos: the hopping bunny in software 3D, and a
  plasma, recorded frame-exactly as looping GIFs, then MP4 at 60 frames
  a second.
- **21:08** The OS kernel, `os.bhop`: ring 3, `syscall`, an ELF loader,
  and enough Linux system calls for static musl programs and dynamic
  glibc ones. The native backend miscompiled a quotient used as a slice's
  length (bhop-lang/bhop#17); `mm.zero` still works around it.
- **21:38** Processes, a file tree from the Multiboot modules,
  `/dev/fb0`, and `bsh`, a shell in BunnyHopper.
- **22:44** Preemptive multitasking on the timer, after zsos's scheduler,
  and background jobs in the shell.

## Sunday 13 December: Unix, disks, USB and the desktop

- **01:33** Pipes, threads, epoll, futexes, the PS/2 keyboard;
  pipelines in bsh.
- **01:48** Signals with handlers, process groups, a terminal line
  discipline.
- **01:58** zsh runs, on a terminal on the VGA screen, with BusyBox.
- **02:17** Files in memory can be written, created, renamed and
  removed; `#!` scripts.
- **02:23** Job control.
- **09:15** A second miscompile, one register passed as both slices'
  pointers in `normalize` at `--opt=2` and above (bhop-lang/bhop#26),
  had given new files garbage paths. The compiler fixed it in da3cb9c,
  and the workaround went.
- **11:08** ATA disks, MBR and GPT partitions, a read-write ext2.
- **11:48** A page cache: files as pages instead of one block of at most
  4 MiB.
- **12:12** PCI, xHCI, a USB keyboard and USB sticks.
- **12:18** SATA on AHCI, with DMA and NCQ.
- **12:53** Disks wait for their interrupts; 4 KiB-sector disks.
- **13:34** The IO-APIC, and USB hotplug.
- **14:02** IDE by bus-master DMA: a 40 MiB `dd` went from 3.7 s by PIO
  to 0.16 s.
- **14:42** The frame table, Unix sockets, and Weston, headless.
- **15:38** Weston on the screen: DRM, evdev, pseudo-terminals, the
  desktop shell.
- **16:29** wlbunny, on a Wayland library written in BunnyHopper that
  speaks the wire protocol itself; at 17:18 its own window decorations.
- **19:29** Firefox 161 on Weston. It needed a `/proc` of processes,
  memfd seals, a per-thread GS base (for wasm2c's sandboxed libraries),
  and copy-on-write memory: before that, its forks copied every page and
  ran out of memory. Loading a program from a disk also turned up a
  kernel bug: the task came back from waiting for the disk to the old
  program's page tables, and loaded the rest of the program into the old
  address space.
- **20:13** A page cache that outlives `close`, with read-ahead, and
  file pages read when touched. Before it, each Firefox process read
  `libxul.so` from the disk again, a page at a time, and starting took a
  minute.
- **23:24** The page cache lets pages go one by one, least recently used
  first.
- **23:25** TCP/IP: an e1000 driver, an IPv4 stack, Internet sockets;
  Firefox online.

## Monday 14 December: sound, self-hosting, and the Pi

- **01:44** RAM above 4 GiB, the splash screen into the desktop, and
  faster networking: QEMU's user network answers a connection only when
  something wakes its main loop, so every connection and DNS query had
  waited half a second until the card's throttled transmit interrupt did:
  20 small fetches went from 9.5 s to 0.13 s.
- **04:07** Sound: HD audio, `/dev/dsp`, PulseAudio, YouTube with sound
  in Firefox. And bhopc running on the OS.
- **07:05** The tree organized into `arch/x86`, `kernel`, `drivers`,
  `demos`, `tests` and `tools`.
- **07:28** The OS builds its own kernel, byte for byte as the host
  does.
- **10:35** CPU time, per thread, per process, and children's.
- **11:59** The sources moved under `src/`.
- **18:03** The AArch64 port starts: `kernel.bhop` boots on QEMU's
  Raspberry Pi 4B, and `pi.bhop`, a bring-up kernel, grows the OS
  kernel's AArch64 parts (the GIC, the timer, a program at EL0) through
  the shared `kernel/mm` and `kernel/elf`, until the OS kernel itself
  builds for the Pi from the same `kernel/core`.

## Tuesday 15 December: the Pi at parity

- **00:46** The Pi gets USB on the DWC2, sound on a USB speaker, Weston,
  Firefox, 8 GiB (QEMU patched), and SD cards by DMA.
- **07:16** The scheduler keeps the rotation when a favoured thread
  (PulseAudio's) jumps the queue, and `/proc` no longer stalls the Pi.
  The SD card and USB wait on their interrupts.

What is left is in [todo.md](todo.md) and [arm64.md](arm64.md).
