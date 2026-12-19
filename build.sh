#!/bin/sh
# Builds a kernel from src/$KERNEL.bhop, src/arch/runtime.c and the
# architecture's files in src/arch/$ARCH (boot.S, shims.c, linker.ld and, if
# there is one, $KERNEL.S). KERNEL is kernel (the default), demo, bunny or os.
#   ARCH=x86 (the default): build/$KERNEL.bin, a flat Multiboot image for
#       qemu-system-x86_64 -kernel.
#   ARCH=arm64: build/arm64/$KERNEL.elf for qemu-system-aarch64 -M raspi4b
#       -kernel, and build/arm64/${KERNEL}8.img, the same as a flat image for
#       a Raspberry Pi 4's or 5's firmware (kernel, and pi: the OS kernel's
#       bring-up, with user/hello.c for AArch64 musl in it). Needs clang,
#       llvm-objcopy-18, and lld from zig (uvx).
# BHOPC selects the compiler (default: bhopc on PATH).
set -eu
cd "$(dirname "$0")"
BHOPC=${BHOPC:-bhopc}
OPT=${OPT:-3}
KERNEL=${KERNEL:-kernel}
ARCH=${ARCH:-x86}
a=src/arch/$ARCH
case $ARCH in
x86)
    out=build
    mkdir -p $out
    simd=""
    case $KERNEL in demo|bunny) simd="--allow-simd" ;; esac
    "$BHOPC" build --opt="$OPT" --target=x86_64-none --code-model=kernel $simd --emit-obj "$out/$KERNEL.o" "src/$KERNEL.bhop"
    cc=${CC:-cc}
    ld=${LD:-ld}
    objcopy=${OBJCOPY:-objcopy}
    case $ld in *lld*) ldflags=${LDFLAGS:-} ;; *) ldflags=${LDFLAGS:---no-warn-rwx-segments} ;; esac
    cflags="-m64 -mcmodel=kernel -ffreestanding -fno-pie -fno-stack-protector -mno-red-zone -mgeneral-regs-only -O2 -Wall -Wextra"
    $cc -c $cflags -o $out/shims.o $a/shims.c
    $cc -c $cflags -o $out/runtime.o src/arch/runtime.c
    $cc -c -m64 -o $out/boot.o $a/boot.S
    objs="$out/boot.o $out/shims.o $out/runtime.o $out/$KERNEL.o"
    if [ "$KERNEL" = os ]; then                  # the splash screen's logo, for os.S
        [ build/png2bgra -nt tools/png2bgra.bhop ] || "$BHOPC" build --opt=3 -o build/png2bgra tools/png2bgra.bhop
        build/png2bgra assets/oslogo.png build/oslogo.bgra
    fi
    if [ -f "$a/$KERNEL.S" ]; then
        $cc -c -m64 -o "$out/${KERNEL}-asm.o" "$a/$KERNEL.S"
        objs="$objs $out/${KERNEL}-asm.o"
    fi
    $ld -n -nostdlib -static $ldflags -T $a/linker.ld -o "$out/$KERNEL.elf" $objs
    $objcopy -O binary "$out/$KERNEL.elf" "$out/$KERNEL.bin"
    echo "built $out/$KERNEL.bin"
    ;;
arm64)
    out=build/arm64
    mkdir -p $out
    "$BHOPC" build --opt="$OPT" --target=aarch64-none --emit-obj "$out/$KERNEL.o" "src/$KERNEL.bhop"
    cc="${CC:-clang --target=aarch64-none-elf}"
    objcopy=${OBJCOPY:-llvm-objcopy-18}
    zig_cmd=${ZIG:-uvx --from ziglang==0.13.0 python -m ziglang}
    cflags="-ffreestanding -fno-pic -fno-stack-protector -mgeneral-regs-only -O2 -Wall -Wextra"
    $cc -c $cflags -o $out/shims.o $a/shims.c
    $cc -c $cflags -o $out/runtime.o src/arch/runtime.c
    $cc -c -o $out/boot.o $a/boot.S
    objs="$out/boot.o $out/shims.o $out/runtime.o $out/$KERNEL.o"
    if [ "$KERNEL" = pi ]; then                  # the program it runs, for pi.S
        $zig_cmd cc -target aarch64-linux-musl -static -O2 -Wall -Wextra \
            -o $out/hello user/hello.c
    fi
    if [ "$KERNEL" = os ]; then                  # the splash screen's logo, for os.S, and the files
        [ build/png2bgra -nt tools/png2bgra.bhop ] || "$BHOPC" build --opt=3 -o build/png2bgra tools/png2bgra.bhop
        build/png2bgra assets/oslogo.png build/oslogo.bgra
        # The text screen's font, VGA's in code page 437, from the host's console-setup font
        # (there is no VGA card to take it from, as the PC's kernel does).
        python3 -I tools/psf2vga.py "${CONSOLE_FONT:-/usr/share/consolefonts/Uni2-VGA16.psf.gz}" $out/font.vga
        [ -d $out/root ] || { echo "no $out/root: ARCH=arm64 user/build.sh" >&2; exit 1; }
        tools/modules-s.sh $out/root > $out/modules.S
        $cc -c -o $out/modules.o $out/modules.S
        objs="$objs $out/modules.o"
    fi
    if [ -f "$a/$KERNEL.S" ]; then
        $cc -c -o "$out/${KERNEL}-asm.o" "$a/$KERNEL.S"
        objs="$objs $out/${KERNEL}-asm.o"
    fi
    $zig_cmd ld.lld -nostdlib -static -T $a/linker.ld \
        -o "$out/$KERNEL.elf" $objs
    $objcopy -O binary "$out/$KERNEL.elf" "$out/${KERNEL}8.img"
    echo "built $out/$KERNEL.elf and $out/${KERNEL}8.img"
    ;;
*)
    echo "ARCH is x86 or arm64" >&2
    exit 2
    ;;
esac
