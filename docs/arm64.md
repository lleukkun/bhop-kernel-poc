# AArch64: Raspberry Pi 4, then 5

## Where it is

The first kernel, `src/kernel.bhop`, builds for AArch64 and boots on QEMU's
Raspberry Pi 4B:

```
$ tools/build-qemu.sh                       # QEMU 11.1.3, pinned, into build/qemu
$ ARCH=arm64 BHOPC=... ./build.sh           # build/arm64/kernel.elf and kernel8.img
$ ARCH=arm64 tools/run.sh
Hello from BunnyHopper, in AArch64 EL1!
on Raspberry Pi 4 (BCM2711, Cortex-A72)
primes below 200000: 17984 (169469 timer ticks)
sha256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
bye
$ echo $?
33
```

`tests/arm64-test.sh` checks that, for the ELF and for `kernel8.img`, the
flat image a Pi's firmware loads.

The OS kernel's AArch64 parts start in `src/pi.bhop` (`KERNEL=pi`), a
bring-up kernel that grows a piece at a time until `os.bhop` can take them.
It has interrupts and the timer, RAM from the firmware, and a Linux
program at EL0: `user/hello.c`, built for AArch64 musl and put in the
image, loaded by the OS's own `kernel/elf` into an address space of
`kernel/mm`'s, with its system calls (AArch64's numbers) and its pages
made when first touched:

```
$ KERNEL=pi ARCH=arm64 ./build.sh && KERNEL=pi ARCH=arm64 tools/run.sh
BunnyHopper on Raspberry Pi 4 (BCM2711, Cortex-A72): the OS kernel's AArch64 bring-up
gic: 224 interrupts
timer: 10 ticks at 100 Hz in 101 ms, counting at 62500000 Hz
memory: 960 MiB for the ARM, 953 MiB of it free
hello: entry 0x0000000001011650, to EL0
Hello from a static musl program on BunnyHopper 0.2 (aarch64)!
  argv[0] = "hello"
  argv[1] = "on a Pi"
  env: HOME=/
  env: TERM=vt100
allocated 599500 bytes in 1000 blocks, and 8 MiB (2048 pages touched)
[hello exited with status 3, 2050 pages made when first touched]
bye
```

### The OS kernel

`src/os.bhop` builds for the Pi as it is (`KERNEL=os ARCH=arm64`), and boots
into busybox's shell. Its tree comes from `ARCH=arm64 user/build.sh`, in
`build/arm64/root`:
- the test programs (`hello`, `fork`, `unix`, `inet`, `pty`, `kms`,
  `epollet`, `cputime` and the rest), built for AArch64 musl;
- glibc's dynamic programs, as on the PC: `hello-glibc` and `resolve`,
  built by zig against glibc 2.39, with Ubuntu's loader and libraries;
- zsh, with its modules, as on the PC;
- with `BHOPC`, BunnyHopper's own: `bhello`, `capture` and the shell,
  `bsh`, as `/bin/bsh`. bhopc's native backend makes AArch64 objects but
  links only the host's programs, so these come from its C backend
  (`--backend=c --target=aarch64-linux`), with zig as `CC`: against glibc
  2.39, with zig's libunwind for the runtime, and an empty `libatomic.a`,
  as zig has its atomics built in;
- Ubuntu 24.04's static busybox, with its shell as `/bin/sh` (bsh isn't
  POSIX, and the tests type into it as into a POSIX shell).

What isn't built comes from Ubuntu 24.04's arm64 packages:
`tools/arm64-debs.lock` pins each one by version and SHA-256 (from
Ubuntu's signed indexes), and `tools/fetch-arm64-debs.sh` fetches them
from the ports archive and checks them. Each was at least two weeks old
when pinned, which for libc6 meant noble's release version: the current
update was six days old, and no signed index still lists the update
before it.

`tools/modules-s.sh` puts the tree in the image, page-aligned, with a
table like Multiboot's module list. There's no boot loader to load files.

```
$ ARCH=arm64 user/build.sh && KERNEL=os ARCH=arm64 ./build.sh && KERNEL=os ARCH=arm64 tools/run.sh
BunnyHopper OS: a kernel in BunnyHopper that runs Linux programs
interrupts: GIC-400, 224 lines; the timer on PPI 27, at 1000 Hz
rtc: none; the clock starts at 1970
net: the loopback only (no card)
memory: 953356 KiB free of 953916 KiB; ...
~ # uname -m; ls /bin | wc -l; inet | tail -1
aarch64
73
inet: all ok
```

`tests/arm64-test.sh` types the test programs, a pipe and a signal handler
into that shell, and checks what they print.

Weston runs on the Pi too: `ARCH=arm64 user/weston.sh` adds it to the
tree, with every library it needs (72) from Ubuntu's arm64 packages,
pinned in `tools/arm64-debs.lock` by `tools/pin-arm64-debs.py`. Its
launchers are the PC's (`weston-headless`, `weston-drm`,
`weston-desktop`, `wl`). Its drm backend finds the card through libudev,
in `/sys`: the Pi has it as Linux's `simpledrm` does, a platform device,
`simple-framebuffer.0`, where the PC's is on PCI. The mouse and keyboard
are QEMU's USB ones. `tests/arm64-weston-test.sh` does what
`tests/os-weston-test.sh` does on the PC: frames counted headless
(`weston-simple-shm`'s and `wlbunny`'s), the drm backend's screenshot,
`weston-clickdot` given a click and two keys, and the desktop shell's
terminal started from its panel, a command typed into it.

The screen is the framebuffer the firmware gives through the mailbox.
`drivers/display` hides which display a machine has: bochs on the PC, this
one on the Pi. So DRM (`/dev/dri/card0`, `simpledrm` by name), mode setting,
page flips and the splash screen are the PC's code on both.
- The text console is VGA's, drawn by `core_aarch64.bhop`: 80 x 25 cells of
  8 x 16, in a 640 x 400 mode of its own, in the framebuffer's first MiB.
- The font is the host's console-setup `Uni2-VGA16`, laid out in code
  page 437 by `tools/psf2vga.py` at build time (`CONSOLE_FONT` picks
  another).
- QEMU shows a part of a virtual screen, at most 2560 lines tall, from an
  x and y offset. That is how a mode and a page flip become an offset and
  a pitch. DRM gets the 8 MiB that every mode can reach.

SD cards are `drivers/sdhci`, a standard SD Host Controller 3.0 driver.
It looks on EMMC2, the Pi 4's card slot, then on EMMC, where an
unpatched QEMU puts the card (`-drive if=sd`, its size a power of two).
Where the controller has ADMA2, as the EMMC2 has, it moves the data by
DMA: up to 256 blocks a command, a descriptor for each 4 KiB page, through a
bounce buffer in the first GiB for memory above it, with the data cache
cleaned and invalidated around it (`mm.dma_sync`). Else a word at a time
through its data port. Cards are `mmcblk0` with `mmcblk0p1` and on,
major 179, as on Linux. QEMU itself reads its image 512 bytes at a time:
by DMA, about 5 MB/s, against 3.5 through the data port.

The cards start polled. Then a request sleeps on the controllers'
interrupt, SPI 126, which EMMC and EMMC2 share, as the PC's SATA disks do
on theirs. A DMA transfer sleeps from its command on, with its end and
the errors signalled, without reading the controller first, as Linux
does. On QEMU that matters: its ADMA does five descriptors and the rest
on a timer, but any read of the controller finishes the transfer at
once. The kernel monitor's `disks` counts the interrupts.

USB is `drivers/usb` as on the PC, its host controller the SoC's DWC2
(`usb_aarch64.bhop`; the PC's xHCI is `usb_x86_64.bhop`). What is above
the controller is shared: addressing and configuring devices, keyboards,
mice, sticks, hubs and hotplug. The DWC2 has one port, a Pi 4's USB-C
port, and QEMU puts a hub on it, with the devices on the hub: ports are
named 1.1, 1.2 and on. One channel does every transfer. A task's
transfer (a stick's, a request to a device) sleeps until the channel
halts, on the controller's interrupt (SPI 73), as the SD card's do; from
the timer, which can't sleep, it tries the keyboards', mice's and hubs'
interrupt endpoints every 2 ms, and looks at the root port. The kernel
monitor's `disks` counts the transfers that slept. Its DMA reaches only
the first GiB of RAM, at bus address 0xC0000000 + pa, so `mm`'s low zone
(`DMA32_END`) is 1 GiB on AArch64, and the driver bounces transfers from
above it, with the data cache cleaned and invalidated around them, as the
SD card's. Not done yet: split transactions (a full- or low-speed device
on a high-speed hub, which a real Pi needs for a keyboard behind a USB 2
hub). QEMU has none: its hub takes any speed.

The network goes through a USB Ethernet adapter, CDC ECM (QEMU's
`usb-net`; many real adapters too), as QEMU 11.1's raspi4b has no GENET,
the Pi 4's own Ethernet. The core takes an e1000 if there is one, else
the USB card: frames received are queued as the driver polls its bulk
endpoint, and frames sent are queued for the `usb` kernel task, as the
network stack sends from the timer too, where a USB request can't wait.
It does DHCP and TCP like the PC's, slower: about 300 KB/s. The bulk
endpoint is polled as an interrupt transfer (the device sees the same IN
token): a bulk one's NAK isn't the end of it, as the controller tries
again until it gets something.

Sound is a USB speaker (QEMU's `usb-audio`), as QEMU has none of the
Pi's own: `drivers/sound` is the card `/dev/dsp` plays on, HD audio on
the PC (`sound_x86_64.bhop`, forwarding to `drivers/hda`) and the
speaker on the Pi (`sound_aarch64.bhop`). The Pi's keeps HD audio's
ring, and the timer sends from it what is due, a packet of 1 ms (192
bytes at 48 kHz) at a time, isochronous, a few packets ahead. Only
48 kHz: SNDCTL_DSP_SPEED answers 48000 whatever is asked, as OSS allows. The PC's
xHCI driver has no isochronous transfers, so there a USB speaker is
only listed.

The kernel is `src/kernel/core/`:
- `core.bhop` is the kernel, for both architectures.
- `core_x86_64.bhop` and `core_aarch64.bhop` have what differs:
  - the system call's and the exception's entry and exit;
  - the saved user state and the signal frame (Linux's `rt_sigframe` for
    each);
  - the console (COM1 and the VGA screen, or the PL011), interrupts (the
    APIC, or the GIC);
  - RAM and the files at boot (Multiboot's tables, or the mailbox and the
    image's own table).

The kernel's internal formats stay x86-64's: `mm`'s page entries, the
system call numbers, `struct stat`. `core_aarch64.bhop` translates
between the two:
- AArch64's generic system call numbers, to x86-64's;
- `openat`'s and `fcntl`'s flags, which differ (`O_DIRECTORY` & co.);
- `clone`'s argument order;
- the 128-byte `struct stat`, and `epoll_event`'s 16 bytes.

A signal handler returns through its `sa_restorer` when it has
SA_RESTORER, as musl's has. glibc's on AArch64 has none: Linux returns it
through the vDSO's `__kernel_rt_sigreturn`. Here a "sigpage" stands in for
that: one read-only page above every program's stack, with
`mov x8, #139; svc #0`.

The AArch64 OS found a bhopc bug. Its AArch64 backend folded `~t` into a
`bic` when an AND with an immediate mask used it (`~t & 0xFFFF`, the
checksum's `fold`), but it never put the mask in a register. So every
packet on the loopback failed its checksum, and `inet` hung in `connect`.
The fix is on the `target-sources` branch, with a driver test
(`native-arm64-not-and-immediate`).

### The address space

The address space is the PC's: AArch64 with 48-bit addresses and 4 KiB
pages has the same four levels of 512 entries as x86-64, and its upper
half (TTBR1) holds both the direct map at `0xFFFF800000000000` and the
kernel at `0xFFFFFFFF80000000`, so `mm`, `elf` and `os.bhop` keep their
constants. What differs is the entries' format: `kernel/mm` sees every
entry in x86-64's and goes through `mm_x86_64.bhop` (the entries as they
are, CR3) or `mm_aarch64.bhop` (descriptors translated, TTBR0 and TTBR1)
to read and write one. `kernel/elf` has its machine and platform in
`elf_x86_64.bhop` and `elf_aarch64.bhop`.

- Ubuntu 24.04's QEMU is 8.2. The `raspi4b` machine came in 9.0, so
  `tools/build-qemu.sh` builds 11.1.3. The tarball is pinned by its SHA-256,
  which was checked against the QEMU release key's signature. Only
  `qemu-system-aarch64` is built, into `build/qemu`.
- QEMU's `raspi4b` has 2 GiB and refuses any other `-m`, where Pi 4 boards
  come with 1, 2, 4 or 8 GiB. `tools/qemu-raspi4b-ram.patch` (applied by
  `build-qemu.sh`) has `-m 1G`, `2G`, `4G` or `8G` set the board's revision
  code, which the firmware's mailbox reports. QEMU already maps RAM past
  1 GiB, under the peripherals' window. The tests boot the OS kernel with
  8 GiB (`MEM` to change it), so that memory past 4 GiB is used too.
- The kernel takes the RAM from 0 that `GET_ARM_MEMORY` gives (below the
  GPU's, in the first GiB), and the rest from 1 GiB up as the board's
  revision code says (`GET_BOARD_REVISION`), but for the peripherals' hole
  from `0xFC000000` to 4 GiB.
- QEMU's `raspi4b` puts the SD card on the EMMC, the older controller,
  with no DMA, and leaves the EMMC2 empty. A real Pi 4's card slot is on
  the EMMC2, and the EMMC goes to the Wi-Fi. The EMMC2 has DMA (SDMA and
  ADMA2) to physical addresses; Linux uses its ADMA2.
  `tools/qemu-raspi4b-emmc2.patch` (applied by `build-qemu.sh`) puts the
  card there, with that DMA in its capabilities.
- The C and assembly are compiled by clang (`--target=aarch64-none-elf`),
  linked by the lld in zig 0.13.0 (from `uvx`, as `user/build.sh` uses it),
  and made flat by `llvm-objcopy-18`. bhopc compiles the BunnyHopper with
  its native AArch64 backend (`--target=aarch64-linux --emit-obj`).
- bhopc needs a fix for this. It chose a module's `_x86_64` or `_aarch64`
  files (spec 10.7) by the host, not by `--target`. So an AArch64 build got
  `arch/machine`'s x86 file, and std's `target.ARCH` said `X86_64`. Branch
  `target-sources` (on `volatile-access`) selects by the native backend's
  target. x86 builds are byte-identical with it.

## The layout

| File | Role |
|---|---|
| `src/arch/machine/machine_x86_64.bhop`, `machine_aarch64.bhop` | what `kernel.bhop` needs from the hardware: the serial line, a clock, a screen, an exit. bhopc compiles one of the two, by the target. |
| `src/arch/arm64/boot.S` | parks cores 1–3. Drops from EL3 or EL2 to EL1, zeroes `.bss`, and maps 512 GiB 1:1 (cached RAM, device memory from `0xFC000000` up). Turns on the MMU, caches and FP/SIMD, installs exception vectors, and calls `kmain(device tree)`. An exception or IRQ, from EL1 or EL0, saves every register, FP/SIMD too, in an 816-byte frame, around `kexc()` or `kirq()`; `exception_return` restores it. At EL3 (only under QEMU) it does the armstub's part of the GIC: every interrupt in group 1, if the GIC has security extensions. QEMU's has none, so group 0 is the one to use. |
| `src/arch/arm64/shims.c` | system registers (`MIDR_EL1`, `CNTVCT_EL0`). The semihosting exit: QEMU's status is `(code << 1) | 1`, as `isa-debug-exit` gives. Exception reports. |
| `src/arch/arm64/gic/` | the GIC-400: every interrupt off, then `enable`, `ack` and `eoi`, at the Pi 4's or the Pi 5's addresses |
| `src/pi.bhop` | the bring-up kernel: the GIC, and the EL1 virtual timer (PPI 27) ticking at 100 Hz, by `kirq`; RAM from the mailbox (`GET_ARM_MEMORY`) for `mm`; `hello` at EL0, its system calls and faults by `kexc` |
| `src/arch/arm64/linker.ld` | `.boot` at `0x80000`, where the firmware and QEMU load it; the rest linked at `0xFFFFFFFF80000000` up, as on x86 |
| `src/kernel/mm/mm_x86_64.bhop`, `mm_aarch64.bhop` | the page tables' entries and the address space's register, for `mm`'s code (above) |
| `src/kernel/elf/elf_x86_64.bhop`, `elf_aarch64.bhop` | the ELF machine, the platform string |
| `src/arch/arm64/pi.S` | `user/hello`, built for AArch64 musl by `build.sh`, in the bring-up kernel's image |
| `src/kernel/core/core_aarch64.bhop` | the OS kernel's AArch64 part (above): `kexc` (system calls by `svc`, page faults by ESR's abort codes, the rest as signals), `kirq` (the GIC and the timer's tick at 1000 Hz), the frames, the system calls' translation, the sigpage |
| `src/arch/arm64/os.S` | the OS kernel's task switch (`switch_stack`: x19–x30 and d8–d15), the way into a new task, `wfi` for idle, `TPIDR_EL0` |
| `src/arch/arm64/mbox/` | the firmware's mailbox: the ARM's RAM (`GET_ARM_MEMORY`), the board's revision (`GET_BOARD_REVISION`) |
| `tools/modules-s.sh` | the tree as an assembly file: its files in the image, and their table |
| `tools/fetch-arm64-debs.sh`, `tools/arm64-debs.lock` | Ubuntu's arm64 packages for the Pi's tree (busybox, glibc, zsh), pinned by their SHA-256 |
| `tools/psf2vga.py` | the text console's font, from the host's console-setup font |
| `src/drivers/display/`, `src/drivers/sdhci/` | the display (bochs or the firmware's framebuffer), SD cards |
| `src/drivers/usb/` | USB: `usb.bhop` for both, `usb_x86_64.bhop` (xHCI), `usb_aarch64.bhop` (DWC2) |
| `src/drivers/sound/` | the card `/dev/dsp` plays on: HD audio, or a USB speaker |
| `src/arch/runtime.c` | the C runtime both architectures share: `bhop_panic`, stubs, `memcpy` & co. It was split out of `src/arch/x86/shims.c`. |

The MMU is turned on early for a reason: with it off, every access is to
device memory, where an unaligned load faults.

One image serves both boards. `machine_aarch64.bhop` tells the Pi 4 from
the Pi 5 by the CPU's part number in `MIDR_EL1`: Cortex-A72 or A76.

## On a real Raspberry Pi 4

Not tried yet. Copy `kernel8.img` to the boot partition, with the
firmware's files, and put this in `config.txt`:

```
arm_64bit=1
kernel=kernel8.img
kernel_address=0x80000
enable_uart=1
dtoverlay=disable-bt        # UART0 (the PL011) on GPIO 14/15, as QEMU has it
```

The serial line is 115200 8N1 on GPIO 14 (TX) and 15 (RX). The kernel
parks its core where QEMU would exit.

## The OS kernel: what porting it meant, and what is left

Items 1 to 4 are done; of 5, the console, the screen, SD cards and USB;
of 6, the programs, busybox, glibc's and zsh.
What an AArch64 OS kernel needs:

1. **Entry and exit of the kernel.**
   - x86 has `syscall`/`sysret`, the IDT, the TSS and the GDT.
   - AArch64 has `svc` and the exception vectors (`VBAR_EL1`), with
     `SP_EL0`/`SP_EL1`, `ELR_EL1` and `SPSR_EL1`.
   - `os.S`'s `switch_stack`, `set_kernel_stack`, `set_full_return` and
     `syscall_return_address` become `arm64/os.S`. The saved user state
     changes: x0–x30, sp, pc, pstate, and the FP/SIMD registers v0–v31.
2. **Page tables.**
   - x86's are PML4 entries; AArch64 uses `TTBR0_EL1` for the user half and
     `TTBR1_EL1` for the kernel's half.
   - Entries have different bits: AF, AP, UXN/PXN, attribute indexes. A
     4 KiB granule keeps `mm.PAGE`.
   - Faults report through `ESR_EL1`/`FAR_EL1`, not `CR2` and error codes.
   - The direct map at `0xFFFF800000000000` has to move into TTBR1's range.
   - Copy-on-write needs the read-only/dirty handling; there is no
     hardware dirty bit before ARMv8.1.
3. **System calls.**
   - AArch64 Linux uses the generic table: different numbers, and no
     `open`, `stat`, `fork`, `pipe`, `poll` or `select`. Only `openat`,
     `newfstatat`, `clone`, `pipe2`, `ppoll` and `pselect6`.
   - The dispatcher needs a second table. Most handlers stay as they are.
   - Signal frames change: `rt_sigreturn`, `sigcontext`, and the FP/SIMD
     record.
4. **Interrupts and time.**
   - The APIC and IO-APIC become the GIC-400: distributor and CPU
     interface. On a Pi 4 they're at `0xFF841000`/`0xFF842000`.
   - The PIT/TSC become the generic timer: `CNTV_*`, PPI 27.
   - `kernel/clock` already reads time through one function.
5. **Devices.** QEMU 11.1's raspi4b has no PCIe and no GENET Ethernet
   (its `docs/system/arm/raspi.rst`); its USB is the SoC's own DWC2
   controller, the USB-C port on a real Pi 4. QEMU 11.2 (11.1.94 in
   December 2026, not released yet) adds the PCIe root complex, with INTx
   interrupts but no MSI yet, and GENET. PWM, and so the headphone jack, is
   in neither. With PCIe, a Pi gets what the PC has: `qemu-xhci` for our
   xHCI driver (which a real Pi 4's USB-A ports are too: a VL805 behind
   PCIe), and `intel-hda,msi=off` for our HD audio driver, so `/dev/dsp`,
   PulseAudio and Firefox's sound as now. A Pi OS needs:
   - the mailbox's framebuffer, for DRM and `/dev/fb0`;
   - the EMMC2 SD controller, for `blk`;
   - the PL011 for the console;
   - the BCM2711's PCIe root complex, and INTx through the GIC (the
     drivers use MSI on the PC), for xHCI, HD audio and maybe e1000 or AHCI;
   - GENET, the Pi's own Ethernet.

   `tools/build-qemu.sh` moves to 11.2.0 when it has been out two weeks.

   On QEMU's `virt` machine there is virtio and PCIe, so an intermediate
   step could be `virt` with virtio-blk, virtio-net and virtio-gpu.
6. **User programs.**
   - `user/build.sh` builds for x86-64 with musl through zig. For AArch64
     it's `-target aarch64-linux-musl`, and bhopc's `--target=aarch64-linux`.
   - busybox for AArch64, static: Ubuntu's, pinned (done).
   - The OS's own `bhopc` would need its AArch64 backend and an AArch64
     host build.

The order I'd take:
- interrupts and the timer (a tick on the GIC): done, in `src/pi.bhop`;
- page tables and EL0 (run a static `hello`): done, with `kernel/mm` and
  `kernel/elf` for both;
- the system-call table, and the OS kernel on the Pi: done, into
  busybox's shell;
- the I-cache: done. A program's page that it may run is cleaned from
  the data cache and invalidated in the instruction cache (`dc cvau`,
  `ic ivau`, by `sync_icache`) as its entry is set, after the kernel has
  written it (the ELF loader, a file's page, a copy-on-write copy), as
  Linux does; fork's shared pages are left alone (`st_known`). EL0 may do
  the same itself (SCTLR's UCI and UCT), as a JIT does: `user/jit.c`.
  QEMU's caches are coherent, so only a real Pi shows the difference;
- the SD card and ext2: done, by DMA, on its interrupt;
- the framebuffer: done, with DRM;
- USB through the SoC's DWC2 controller: done (keyboards, mice, sticks,
  hubs, hotplug), a task's transfers on its interrupt; split transactions
  next, untested on QEMU, which has none;
- the network: done, on a USB Ethernet adapter (CDC ECM); GENET, the
  Pi 4's own, when QEMU has it;
- sound: done, on a USB speaker; the Pi's own (its PWM jack, HDMI)
  isn't in QEMU;
- glibc's dynamic programs and zsh: done, from Ubuntu's arm64 packages;
- Weston: done, from Ubuntu's arm64 packages, on the framebuffer with
  USB input; PulseAudio, on the USB speaker;
- Firefox: done (`ARCH=arm64 user/firefox.sh`: Mozilla's aarch64 tarball
  on an SD card's image, GTK from Ubuntu's arm64 packages), headless and
  in Weston, a video and its sound through PulseAudio on the USB speaker
  (`tests/arm64-firefox-test.sh`). On the emulated CPU its sound comes in
  pieces, more or less, run to run;
- with QEMU 11.2: PCIe, then xHCI (keyboards, sticks) and HD audio.

## Raspberry Pi 5

QEMU has no Pi 5. Its raspi code lists the BCM2712 but doesn't model it,
and there is no `raspi5` machine. Testing means the real board, or QEMU
`virt` with `-cpu cortex-a76`, which covers the CPU only. What differs from
a Pi 4, for this kernel:

- **CPU**: Cortex-A76, ARMv8.2. It has hardware access and dirty flags
  (ARMv8.1), and it takes the 4 KiB granule. Pi OS's own kernel for it uses
  16 KiB pages; ours stays at 4 KiB.
- **Peripherals** are in a window at `0x10_7C00_0000` (from Linux's
  `bcm2712.dtsi`), above 4 GiB. The boot map covers it, as device memory.
  - The debug UART (the three-pin connector) is a PL011 at
    `0x10_7D00_1000`. Its clock is 9.216 MHz, so its divisors differ from
    the Pi 4's. For now the kernel keeps what the firmware set.
  - The mailbox is at `0x10_7C01_3880`.
  - The GIC-400 is at `0x10_7FFF_9000` (distributor) and `0x10_7FFF_A000`
    (CPU interface).
- **Most I/O is on RP1**, a chip of its own behind PCIe: the header's GPIO
  and UARTs, Ethernet, USB and the camera and display ports. The firmware
  brings PCIe and RP1 up, but a kernel that wants any of them needs a PCIe
  driver for the BCM2712's root complex and RP1's register map. The PC's
  PCI code helps little there: the root complex is brought up and reached
  differently.
- **Boot**:
  - The firmware loads `kernel_2712.img`, or what `kernel=` names. With
    `kernel_address=0x80000` our image is where it was linked.
  - The other cores wait in the trusted firmware (bl31) for a PSCI
    `CPU_ON` through `smc`; there's no spin table. So only core 0 comes in,
    at EL2, which `boot.S` handles.
  - `config.txt` needs `enable_uart=1` (and `uart_2ndstage=1` to see the
    firmware on it).
- **Display**: the firmware's framebuffer through the mailbox works, as on
  the Pi 4, but there's less that `config.txt` can set.

So the Pi 5 port is the Pi 4 port plus:
- the UART's clock;
- the GIC's address;
- PSCI to start the other cores;
- for any device past the debug UART and the framebuffer, PCIe and RP1.

The first kernel should already run on a Pi 5 as it is; that's untested.
