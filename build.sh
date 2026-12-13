#!/bin/sh
# Builds build/$KERNEL.bin, a flat Multiboot image for qemu-system-x86_64
# -kernel, from boot.S, shims.c, $KERNEL.bhop and, if there is one,
# $KERNEL.S. KERNEL is kernel (the default), demo, bunny or os.
# BHOPC selects the compiler (default: bhopc on PATH).
set -eu
cd "$(dirname "$0")"
BHOPC=${BHOPC:-bhopc}
OPT=${OPT:-3}
KERNEL=${KERNEL:-kernel}
mkdir -p build
"$BHOPC" build --opt="$OPT" --emit-obj "build/$KERNEL.o" "$KERNEL.bhop"
cc -c -m64 -mcmodel=kernel -ffreestanding -fno-pie -fno-stack-protector -mno-red-zone -mgeneral-regs-only -O2 \
    -Wall -Wextra -o build/shims.o shims.c
cc -c -m64 -o build/boot.o boot.S
objs="build/boot.o build/shims.o build/$KERNEL.o"
if [ "$KERNEL" = os ]; then                  # the splash screen's logo, for os.S
    python3 assets/png2bgra.py assets/oslogo.png build/oslogo.bgra
fi
if [ -f "$KERNEL.S" ]; then
    cc -c -m64 -o "build/${KERNEL}-asm.o" "$KERNEL.S"
    objs="$objs build/${KERNEL}-asm.o"
fi
ld -n -nostdlib -static --no-warn-rwx-segments -T linker.ld -o "build/$KERNEL.elf" $objs
objcopy -O binary "build/$KERNEL.elf" "build/$KERNEL.bin"
echo "built build/$KERNEL.bin"
