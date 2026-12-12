/* .boot runs at its physical address, 1 MiB; the rest of the kernel is
 * linked 2 GiB below the top of the address space and loaded right after
 * it (boot.S maps both). objcopy -O binary turns this into the flat image
 * that boot.S's Multiboot header describes. */
ENTRY(_start)
KVMA = 0xFFFFFFFF80000000;

SECTIONS
{
    . = 1M;
    _load_start = .;
    .boot : {
        KEEP(*(.multiboot))
        *(.boot.text)
        *(.boot.data)
    }
    . = ALIGN(4096) + KVMA;
    .text : AT(ADDR(.text) - KVMA) { *(.text .text.*) }
    .rodata : AT(ADDR(.rodata) - KVMA) { *(.rodata .rodata.*) }
    .data : AT(ADDR(.data) - KVMA) { *(.data .data.*) *(.got .got.*) }
    _load_end_phys = . - KVMA;
    .bss : AT(ADDR(.bss) - KVMA) { *(COMMON) *(.bss .bss.*) }
    . = ALIGN(4096);
    _bss_end_phys = . - KVMA;
    /DISCARD/ : { *(.note .note.*) *(.comment) *(.eh_frame) }
}
