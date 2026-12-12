#!/bin/sh
# Builds build/$KERNEL.elf (Multiboot, for qemu-system-x86_64 -kernel) from
# boot.S, shims.c and $KERNEL.bhop: KERNEL is kernel (the default) or demo.
# BHOPC selects the compiler (default: bhopc on PATH).
set -eu
cd "$(dirname "$0")"
BHOPC=${BHOPC:-bhopc}
OPT=${OPT:-3}
KERNEL=${KERNEL:-kernel}
mkdir -p build
"$BHOPC" build --opt="$OPT" --emit-obj "build/$KERNEL.o" "$KERNEL.bhop"
cc -c -m64 -ffreestanding -fno-pie -fno-stack-protector -mno-red-zone -mgeneral-regs-only -O2 \
    -Wall -Wextra -o build/shims.o shims.c
cc -c -m64 -o build/boot.o boot.S
ld -n -nostdlib -static --no-warn-rwx-segments -T linker.ld -o "build/${KERNEL}64.elf" build/boot.o build/shims.o "build/$KERNEL.o"
# QEMU's Multiboot loader takes only 32-bit ELF; the entry point is 32-bit code.
objcopy -O elf32-i386 "build/${KERNEL}64.elf" "build/$KERNEL.elf"
echo "built build/$KERNEL.elf"
