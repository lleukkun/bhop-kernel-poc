# A bare-metal x86-64 kernel in BunnyHopper (proof of concept)

QEMU boots it with Multiboot. `boot.S` switches to 64-bit long mode and calls
`kmain` in `kernel.bhop`, which runs with no OS, no libc and no BunnyHopper
runtime:

```
$ ./build.sh && ./run.sh
Hello from BunnyHopper, in x86-64 long mode!
primes below 200000: 17984 (3967194 cycles)
sha256("abc") = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
bye
$ echo $?
33
```

It writes to the serial port and the VGA text screen (`screenshot.py` saves
`build/screen.png`; below is one), counts primes with a sieve on the stack, and hashes with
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
qemu-system-x86_64 -accel kvm -kernel build/bunny.elf      # in a window, until closed
KERNEL=bunny ./run.sh -append once                         # one lap, serial only
KERNEL=bunny ./record.py                                   # build/bunny.gif
KERNEL=bunny FORMAT=mp4 RECORD_ARGS=fps60 ./record.py      # build/bunny.mp4, needs ffmpeg
```

`record.py` is a [uv](https://docs.astral.sh/uv/) script. It boots the kernel
with `record` on its command line: the kernel then runs on exact time instead
of the clock, announces each frame on the serial port and waits while
`record.py` takes a screendump, so the GIF or video is one exact loop. The
bunny's frames are 1/20 s apart, or 1/60 s with `fps60`; the plasma's are
every fourth of its 256.

## How

| File | Role |
|---|---|
| `boot.S` | Multiboot header; identity-maps 1 GiB, enables SSE, enters long mode with an 8 MiB stack, calls `kmain` with the Multiboot information |
| `kernel.bhop` | the kernel: `@export("kmain")`, MMIO through `int_to_ptr` and `raw_slice_mut`, port I/O through `extern fn` |
| `shims.c` | what BunnyHopper can't express or would get from its runtime: `inb`/`outb`/`rdtsc`, `bhop_panic`, stubs for `@export`'s enter/leave, the allocator and formatting, and `memcpy` & co. |
| `linker.ld` | links at 1 MiB, Multiboot header first |
| `build.sh` | `bhopc build --emit-obj`, `cc -ffreestanding`, `ld`, then `objcopy` to ELF32 for QEMU's Multiboot loader; `KERNEL=bunny` or `KERNEL=demo` builds a demo |
| `bunny.bhop`, `demo.bhop` | the mode 13h demos (above) |
| `vga/vga.bhop` | what they share: mode 13h, serial, timing, a 5x7 font, `volatile_store` to the screen, the command line and the recording handshake |
| `run.sh` | QEMU (KVM if it can) with serial on stdout and `isa-debug-exit`; status 33 is success |
| `screenshot.py`, `record.py` | a PNG of the screen, or a GIF of one loop, through QEMU's monitor |

Requires `qemu-system-x86_64`, GCC, binutils and a `bhopc` built from
https://github.com/bhop-lang/bhop (tested at commit 32fd4d3; the demos need
bhop-lang/bhop#15, tested at d5f9313). `BHOPC` selects
the compiler, by default `bhopc` on `PATH`:

```
BHOPC=path/to/bhop/bootstrap/build/bhopc ./build.sh && ./run.sh
```

## What it relies on, and what's missing

- `bhopc build --emit-obj <file.o>` exists but isn't in the usage text or the
  docs. The object refers to a handful of runtime functions: `bhop_panic`,
  `bhop_export_enter`/`leave` (around every `@export` call), formatting, and,
  because every function of an imported module is in the object whether
  used or not, the allocator and string buffers. `shims.c` stubs them all.
- No inline assembly: every privileged instruction is a C function.
- `volatile_load` and `volatile_store` are new in bhop-lang/bhop#15.
  `kernel.bhop` still writes the text screen with ordinary stores, which
  survive because the native backend doesn't remove them, not because
  anything guarantees it; the demo uses `volatile_store`.
- No freestanding target, no way to replace the allocator, no sections or
  interrupt-handler functions. Interrupts stay off throughout.
- Codegen assumptions (red zone, SSE use, code model) are unchecked; the boot
  stub enables SSE and interrupts never run, so neither matters here.

## Related

- bhop-lang/bhop#13: freestanding builds, what's missing.
- bhop-lang/bhop#14: draft spec for GCC-style inline assembly.
- bhop-lang/bhop#15: `volatile_load` and `volatile_store`.
- `pkg/digest` is a copy of bhop-lang/bhop#10, under BunnyHopper's license
  (`pkg/digest/README.md`).
