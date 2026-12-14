# To do

## Organize the tree: drivers in `drivers/`, less at the top

The top level has grown to some 50 entries: every module of the kernel is
a directory of its own beside the demos, the test scripts and the tools.
A layout to move to:

- `drivers/`: the device drivers, one directory each, as now:
  `ahci`, `blk` (IDE), `bochs`, `e1000`, `usb` (xHCI), `vga`, `pci`. The
  x86-only ones (`apic`, and the PIT, i8042 and CMOS code that is still
  in `os.bhop`) under `arch/x86/` (or `drivers/x86/`), so that what an
  arm64 kernel replaces is in one place.
- The kernel's own modules (`mm`, `pages`, `elf`, `ext2`, `net`, `clock`,
  `acpi`) under `kernel/`, or left at the top once the rest has moved.
- `os.bhop` itself, at about 12 000 lines, split: the console and
  terminal, processes and signals, files and `/proc`/`/sys`, sockets and
  netlink, DRM and evdev, the splash screen.
- `tests/`: the `os-*-test.sh` and `os-*-test.py` scripts (and
  `os-screenshot.py`), with `os-test.sh` running them.
- `demos/`: the mode 13h demos and their modules (`kernel.bhop`,
  `demo.bhop`, `bunny.bhop`, `fbbunny.bhop`, `wlbunny.bhop`, `gfx/`,
  `hop/`, `wayland/`), and `run.sh`, `record.py`, `screenshot.py`.
- `tools/`: build helpers like `assets/png2bgra.py` and
  `assets/pngscale.py`.

`bhopc` takes a path: `import "drivers/hda"` finds `drivers/hda/` beside
the root file, and the module in it still imports `"mm"` from beside the
root file too, so moving a driver changes its importers' `import` lines
and nothing else. `drivers/hda`, the sound card's, is the first one
there. `build.sh`, `os-run.sh`, the tests and `user/*.sh` refer to the
paths too.
