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
qemu-system-x86_64 -accel kvm -kernel build/bunny.bin      # in a window, until closed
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

## An OS that runs Linux programs

`os.bhop` is a small operating system kernel, in BunnyHopper, that runs
unmodified Linux x86-64 programs, one at a time, from a shell on the
console (the serial port, mirrored on the VGA text screen):

- static musl programs, and dynamically linked glibc ones through the real
  `ld-linux-x86-64.so.2`, which opens and maps `libc.so.6` itself; `ld.so`
  also runs directly (`ld-linux-x86-64.so.2 ./prog`, or `--list`, which is
  `ldd`);
- an ordinary BunnyHopper program built by `bhopc build`, runtime and all;
- `mm/mm.bhop`: a buddy allocator for physical memory, from the Multiboot
  memory map, and four-level page tables. Each program gets its own address
  space, freed when it exits; `mem` shows that every page came back.
- `elf/elf.bhop`: the ELF loader (`PT_LOAD`, `PT_INTERP`, position-independent
  files) and the initial stack with argv, envp and the auxiliary vector;
- `os.bhop`: ring 3 through `syscall`/`sysretq` and a TSS, about 45 Linux
  system calls (`read`, `write`, `exit`, `brk`, `mmap`, `open`, `fstat`,
  `arch_prctl`, `futex` for one thread, `clock_gettime`, ...), a terminal
  line discipline with echo, backspace, Ctrl-D and Ctrl-C, stack pages added
  on demand, and CPU exceptions that end the program with the status a
  shell would show for the signal (139 for a segmentation fault).
- the Multiboot modules (QEMU's `-initrd`) are the programs and a read-only
  file system, named by the last part of their path.

![The OS console: a musl program, a segmentation fault, a BunnyHopper program, and the memory afterwards](docs/os-screen.png)

```
KERNEL=os ./build.sh
BHOPC=... user/build.sh            # the programs, into build/user
./os-run.sh                        # the console on this terminal; halt to stop
./os-test.sh                       # a scripted session, checked
./os-screenshot.py                 # build/os-screen.png
```

```
bhop$ hello-glibc "one arg"
Hello from a dynamically linked glibc program on BunnyHopper 0.1 (x86_64)!
  argv[0] = "hello-glibc"
  argv[1] = "one arg"
...
[exit 3]
bhop$ crash
crash: segmentation fault at 0x0 (rip 0x1002596)
[exit 139]
bhop$ strace bhello
[12(0x0, 0x7ffff7df6a18, 0x0) = 0x555555561000]
[21(0x7ffff7def5b0, 0x4, 0x55555555fc78) "/etc/ld.so.preload" = -2]
...
Hello from a BunnyHopper program! 1 + ... + 1000 = 500500
[1(0x1, 0x555555561480, 0x3a) = 0x3a]
[231(0)]
```

`user/build.sh` builds the musl programs with zig's C compiler
(`uvx --from ziglang==0.13.0`), and the glibc ones with this machine's
`cc`, copying its `ld.so` and libraries.

To make room for programs in the lower half, `boot.S` maps physical memory
three times (identity, a direct map at `0xFFFF800000000000`, and the
kernel's own addresses at `0xFFFFFFFF80000000`, where everything is linked
now), and the image is a flat binary that the Multiboot header describes,
since QEMU loads only 32-bit ELF.

## How

| File | Role |
|---|---|
| `boot.S` | Multiboot header; maps 1 GiB three times (above), enables SSE and no-execute, enters long mode with an 8 MiB stack, calls `kmain` with the Multiboot information |
| `kernel.bhop` | the kernel: `@export("kmain")`, MMIO through `int_to_ptr` and `raw_slice_mut`, port I/O through `extern fn` |
| `shims.c` | what BunnyHopper can't express or would get from its runtime: `inb`/`outb`/`rdtsc`, `bhop_panic`, stubs for `@export`'s enter/leave, the allocator and formatting, and `memcpy` & co. |
| `linker.ld` | the boot code at 1 MiB, the rest at `0xFFFFFFFF80100000` |
| `build.sh` | `bhopc build --emit-obj`, `cc -ffreestanding -mcmodel=kernel`, `ld`, then `objcopy` to a flat `build/$KERNEL.bin`; `KERNEL=bunny`, `demo` or `os` builds another kernel, with `$KERNEL.S` if there is one |
| `bunny.bhop`, `demo.bhop` | the mode 13h demos (above) |
| `os.bhop`, `os.S`, `mm/`, `elf/` | the OS kernel (above); `os.S` has the system call and exception entry points and the switch to and from ring 3 |
| `user/` | the programs it runs, and `build.sh` for them |
| `os-run.sh`, `os-test.sh`, `os-screenshot.py` | run it, test it, picture it |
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
  interrupt-handler functions. Interrupts stay off throughout; CPU
  exceptions reach BunnyHopper through `os.S`, which saves the registers,
  SSE included, since generated code uses them.
- Codegen assumptions (red zone, SSE use, code model) are unchecked. Linking
  at `-2 GiB` works because the native backend's code is RIP-relative or
  uses 64-bit absolute relocations.
- Globals are module-level `var`s, each access in `unsafe`; slices can only
  be parameters, so the kernel passes `raw_slice(...)` straight to the
  function that uses it.
- The native backend loses a quotient used as `raw_slice`'s length
  (`raw_slice(p, n / 8)` gets a garbage length at `--opt=1` and above; the C
  backend and `--opt=debug` are right; bhop-lang/bhop#17). `mm.zero` uses
  `n >> 3` instead.

## Related

- bhop-lang/bhop#13: freestanding builds, what's missing.
- bhop-lang/bhop#14: draft spec for GCC-style inline assembly.
- bhop-lang/bhop#15: `volatile_load` and `volatile_store`.
- bhop-lang/bhop#17: the `raw_slice` length miscompile.
- `pkg/digest` is a copy of bhop-lang/bhop#10, under BunnyHopper's license
  (`pkg/digest/README.md`).
