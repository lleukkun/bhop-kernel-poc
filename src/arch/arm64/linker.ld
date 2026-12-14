/* .boot runs at its physical address, 0x80000, where the firmware and QEMU
 * load it; the rest of the kernel is linked 2 GiB below the top of the
 * address space and loaded right after it (boot.S maps both). objcopy -O
 * binary turns this into kernel8.img for the firmware; QEMU loads the ELF
 * itself. */
ENTRY(_start)
KVMA = 0xFFFFFFFF80000000;

SECTIONS
{
    . = 0x80000;
    .boot : {
        KEEP(*(.text.boot))
        *(.boot.data)
    }
    . = ALIGN(4096) + KVMA;
    .text : AT(ADDR(.text) - KVMA) { *(.text .text.*) }
    .rodata : AT(ADDR(.rodata) - KVMA) { *(.rodata .rodata.*) }
    .data : AT(ADDR(.data) - KVMA) { *(.data .data.*) *(.got .got.*) }
    . = ALIGN(16);
    __bss_start = .;
    .bss : AT(ADDR(.bss) - KVMA) { *(COMMON) *(.bss .bss.*) }
    . = ALIGN(16);
    __bss_end = .;
    /DISCARD/ : { *(.note .note.*) *(.comment) *(.eh_frame) }
}
