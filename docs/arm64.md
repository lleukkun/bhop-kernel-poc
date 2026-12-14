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
| `src/arch/arm64/boot.S` | parks cores 1–3. Drops from EL3 or EL2 to EL1, zeroes `.bss`, and maps 512 GiB 1:1 (cached RAM, device memory from `0xFC000000` up). Turns on the MMU, caches and FP/SIMD, installs exception vectors, and calls `kmain(device tree)`. An IRQ saves every register, FP/SIMD too, around `kirq()`. At EL3 (only under QEMU) it does the armstub's part of the GIC: every interrupt in group 1, if the GIC has security extensions. QEMU's has none, so group 0 is the one to use. |
| `src/arch/arm64/shims.c` | system registers (`MIDR_EL1`, `CNTVCT_EL0`). The semihosting exit: QEMU's status is `(code << 1) | 1`, as `isa-debug-exit` gives. Exception reports. |
| `src/arch/arm64/gic/` | the GIC-400: every interrupt off, then `enable`, `ack` and `eoi`, at the Pi 4's or the Pi 5's addresses |
| `src/pi.bhop` | the bring-up kernel: the GIC, and the EL1 virtual timer (PPI 27) ticking at 100 Hz, by `kirq`; RAM from the mailbox (`GET_ARM_MEMORY`) for `mm`; `hello` at EL0, its system calls and faults by `kexc` |
| `src/arch/arm64/linker.ld` | `.boot` at `0x80000`, where the firmware and QEMU load it; the rest linked at `0xFFFFFFFF80000000` up, as on x86 |
| `src/kernel/mm/mm_x86_64.bhop`, `mm_aarch64.bhop` | the page tables' entries and the address space's register, for `mm`'s code (above) |
| `src/kernel/elf/elf_x86_64.bhop`, `elf_aarch64.bhop` | the ELF machine, the platform string |
| `src/arch/arm64/pi.S` | `user/hello`, built for AArch64 musl by `build.sh`, in the bring-up kernel's image |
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

## The OS kernel: what porting it means

`src/os.bhop` and its modules are mostly portable already: `mm.PAGE`, no
x86 in the generic code. The x86 parts are behind `extern fn`s and in
`src/arch/x86/os.S` (281 lines). What an AArch64 OS kernel needs:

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
   - busybox for AArch64, static, would have to come from somewhere
     pinned.
   - The OS's own `bhopc` would need its AArch64 backend and an AArch64
     host build.

The order I'd take:
- interrupts and the timer (a tick on the GIC): done, in `src/pi.bhop`;
- page tables and EL0 (run a static `hello`): done, with `kernel/mm` and
  `kernel/elf` for both;
- the system-call table;
- the SD card and ext2 (blk's interface is a sector read);
- the framebuffer;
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
