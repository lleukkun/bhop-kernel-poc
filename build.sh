#!/bin/sh
# Builds kernel.elf (Multiboot, for qemu-system-x86_64 -kernel) from boot.S,
# shims.c and kernel.bhop. BHOPC selects the compiler (default: bhopc on PATH).
set -eu
cd "$(dirname "$0")"
BHOPC=${BHOPC:-bhopc}
OPT=${OPT:-3}
mkdir -p build
"$BHOPC" build --opt="$OPT" --emit-obj build/kernel.o kernel.bhop
cc -c -m64 -ffreestanding -fno-pie -fno-stack-protector -mno-red-zone -mgeneral-regs-only -O2 \
    -Wall -Wextra -o build/shims.o shims.c
cc -c -m64 -o build/boot.o boot.S
ld -n -nostdlib -static --no-warn-rwx-segments -T linker.ld -o build/kernel64.elf build/boot.o build/shims.o build/kernel.o
# QEMU's Multiboot loader takes only 32-bit ELF; the entry point is 32-bit code.
objcopy -O elf32-i386 build/kernel64.elf build/kernel.elf
echo "built build/kernel.elf"
