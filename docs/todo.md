# To do

## Split `os.bhop`

The tree is organized (`src/` with `arch/x86/`, `kernel/`, `drivers/`
and `demos/` in it, and `tests/`, `tools/`); `src/os.bhop` itself, at about 12 000 lines, is still one
module: the console and terminal, processes and signals, files and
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

The x86-only code still in `os.bhop` (the PIT, the i8042 keyboard and
mouse, CMOS, port I/O) belongs under `src/arch/x86/` too.
