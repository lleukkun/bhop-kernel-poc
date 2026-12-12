ENTRY(_start)

SECTIONS
{
    . = 1M;
    .text : {
        KEEP(*(.multiboot))
        *(.text .text.*)
    }
    .rodata : { *(.rodata .rodata.*) }
    .data : { *(.data .data.*) *(.got .got.*) }
    .bss : { *(COMMON) *(.bss .bss.*) }
    /DISCARD/ : { *(.note .note.*) *(.comment) *(.eh_frame) }
}
