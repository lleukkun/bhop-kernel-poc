/* Multiboot (v1) entry: QEMU's -kernel loads us in 32-bit protected mode.
 * Build identity page tables for the first 1 GiB (2 MiB pages), enable SSE,
 * enter 64-bit long mode and call kmain, which is BunnyHopper code. */

    .set MB_MAGIC, 0x1BADB002
    .set MB_FLAGS, 0x00000003          /* page-align modules, memory info */

    .section .multiboot, "a"
    .align 4
    .long MB_MAGIC
    .long MB_FLAGS
    .long -(MB_MAGIC + MB_FLAGS)

    .section .bss
    .align 4096
pml4:   .skip 4096
pdpt:   .skip 4096
pd:     .skip 4096
    .align 16
stack_bottom:
    .skip 8 << 20                      /* 8 MiB stack */
stack_top:

    .section .rodata
    .align 8
gdt64:
    .quad 0
    .quad 0x00AF9A000000FFFF           /* 0x08: 64-bit code */
    .quad 0x00CF92000000FFFF           /* 0x10: data */
gdt64_ptr:
    .word gdt64_ptr - gdt64 - 1
    .quad gdt64

    .section .text
    .code32
    .global _start
_start:
    cli
    mov $stack_top, %esp

    /* PML4[0] -> PDPT, PDPT[0] -> PD, PD[i] -> 2 MiB page i. */
    mov $pdpt, %eax
    or $0x3, %eax
    mov %eax, pml4
    mov $pd, %eax
    or $0x3, %eax
    mov %eax, pdpt
    xor %ecx, %ecx
1:  mov $0x200000, %eax
    mul %ecx
    or $0x83, %eax                     /* present, writable, 2 MiB */
    mov %eax, pd(,%ecx,8)
    inc %ecx
    cmp $512, %ecx
    jne 1b

    mov $pml4, %eax
    mov %eax, %cr3
    mov %cr4, %eax
    or $((1 << 5) | (3 << 9)), %eax    /* PAE, OSFXSR, OSXMMEXCPT */
    mov %eax, %cr4
    mov $0xC0000080, %ecx              /* EFER */
    rdmsr
    or $(1 << 8), %eax                 /* LME */
    wrmsr
    mov %cr0, %eax
    and $~(1 << 2), %eax               /* EM off: allow SSE */
    or $((1 << 31) | (1 << 1)), %eax   /* PG, MP */
    mov %eax, %cr0

    lgdt gdt64_ptr
    ljmp $0x08, $long_mode

    .code64
long_mode:
    mov $0x10, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    mov %ax, %fs
    mov %ax, %gs
    mov $stack_top, %rsp
    mov %ebx, %edi                     /* the Multiboot information, kmain's argument */
    call kmain
2:  cli
    hlt
    jmp 2b

    .section .note.GNU-stack, "", @progbits
