#!/bin/sh
# Builds build/$KERNEL.bin, a flat Multiboot image for qemu-system-x86_64
# -kernel, from src/arch/x86 (boot.S, shims.c, linker.ld), src/$KERNEL.bhop
# and, if there is one, src/arch/x86/$KERNEL.S. KERNEL is kernel (the
# default), demo, bunny or os.
# BHOPC selects the compiler (default: bhopc on PATH).
set -eu
cd "$(dirname "$0")"
BHOPC=${BHOPC:-bhopc}
OPT=${OPT:-3}
KERNEL=${KERNEL:-kernel}
mkdir -p build
"$BHOPC" build --opt="$OPT" --emit-obj "build/$KERNEL.o" "src/$KERNEL.bhop"
cc -c -m64 -mcmodel=kernel -ffreestanding -fno-pie -fno-stack-protector -mno-red-zone -mgeneral-regs-only -O2 \
    -Wall -Wextra -o build/shims.o src/arch/x86/shims.c
cc -c -m64 -o build/boot.o src/arch/x86/boot.S
objs="build/boot.o build/shims.o build/$KERNEL.o"
if [ "$KERNEL" = os ]; then                  # the splash screen's logo, for os.S
    [ build/png2bgra -nt tools/png2bgra.bhop ] || "$BHOPC" build --opt=3 -o build/png2bgra tools/png2bgra.bhop
    build/png2bgra assets/oslogo.png build/oslogo.bgra
fi
if [ -f "src/arch/x86/$KERNEL.S" ]; then
    cc -c -m64 -o "build/${KERNEL}-asm.o" "src/arch/x86/$KERNEL.S"
    objs="$objs build/${KERNEL}-asm.o"
fi
ld -n -nostdlib -static --no-warn-rwx-segments -T src/arch/x86/linker.ld -o "build/$KERNEL.elf" $objs
objcopy -O binary "build/$KERNEL.elf" "build/$KERNEL.bin"
echo "built build/$KERNEL.bin"
