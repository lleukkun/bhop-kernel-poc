# To do

## Split `os.bhop`

The tree is organized (`src/` with `arch/x86/`, `kernel/`, `drivers/`
and `demos/` in it, and `tests/`, `tools/`); the kernel, moved from
`src/os.bhop` into `src/kernel/core/`, is still one module of about
12 000 lines: the console and terminal, processes and signals, files and
`/proc`/`/sys`, sockets and netlink, DRM and evdev, sound, the splash
screen. Splitting it is more than moving text: imports must not form
cycles, and a module sees only another's `pub` declarations, while these
parts call each other both ways (a system call reaches files, files reach
sockets and pipes, all of them wait and wake through the scheduler). It
wants layers, from the bottom: console output and the kernel's
messages, user memory access (`user_ok`), waiting and waking (`block`,
`wake`); then files and descriptors; then the kinds of file (pipes,
sockets, DRM, evdev, `/dev/dsp`), each given its operations rather than
called by name; the system call table on top.

Its x86-only code (the PIT, the i8042 keyboard and mouse, CMOS, the
frames, Multiboot) is now in `core_x86_64.bhop`, beside
`core_aarch64.bhop`: the module's files for each architecture. Some of it
belongs in `src/arch/x86/` modules of its own once the core has layers to
import, as `arch/x86/apic` already is.

## AArch64

See [arm64.md](arm64.md). Done: the SD card, the framebuffer (console
and DRM), USB on the DWC2 (keyboards, mice, hubs, sticks, hotplug), the
network on a USB Ethernet adapter, sound on a USB speaker, glibc's
programs and zsh, BunnyHopper's own programs (bsh, wlbunny), Weston,
PulseAudio, Firefox (headless and in Weston, with sound), up to 8 GiB of
RAM (QEMU patched for it), the SD card by DMA and the SD card and the DWC2
on their interrupts, and the I-cache kept coherent with what the kernel
writes into a program's code (QEMU doesn't need it, a real Pi does).
Next: the DWC2's split transactions (QEMU has none to test them on);
Firefox's sound on the Pi, which comes in pieces on the emulated CPU;
with QEMU 11.2, PCIe, xHCI and HD audio.
