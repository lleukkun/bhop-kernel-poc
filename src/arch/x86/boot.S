/* Multiboot (v1) entry: QEMU's -kernel loads the flat image at 1 MiB and
 * starts it in 32-bit protected mode. Map the first 1 GiB of physical memory
 * three times with 2 MiB pages:
 *
 *   0x0000000000000000  identity, for this code and the demos
 *   0xFFFF800000000000  the direct map, through which the OS kernel reaches
 *                       physical memory once the lower half belongs to a
 *                       user program
 *   0xFFFFFFFF80000000  the kernel, linked there (linker.ld)
 *
 * then enable SSE and no-execute pages, enter 64-bit long mode, move to the
 * kernel's own addresses and call kmain(multiboot information), which is
 * BunnyHopper code. Everything in .boot runs at its physical address. */

    .set KVMA, 0xFFFFFFFF80000000
    .set MB_MAGIC, 0x1BADB002
    .set MB_FLAGS, 0x00010003          /* page-align modules, memory info, addresses below */

    .section .multiboot, "a"
    .align 4
mb_header:
    .long MB_MAGIC
    .long MB_FLAGS
    .long -(MB_MAGIC + MB_FLAGS)
    .long mb_header                    /* where this header is loaded */
    .long _load_start                  /* the image goes here, */
    .long _load_end_phys               /* up to here, */
    .long _bss_end_phys                /* then zeroes up to here */
    .long _start                       /* entry point */

    .section .boot.data, "aw"
    .align 4096
    .global boot_pml4
boot_pml4:  .skip 4096
pdpt_low:   .skip 4096
pdpt_direct: .skip 4096
pdpt_high:  .skip 4096
pd:         .skip 4096                 /* physical 0..1 GiB, shared by all three */

    .align 16
    .global gdt
gdt:
    .quad 0
    .quad 0x00AF9A000000FFFF           /* 0x08: kernel code, 64-bit */
    .quad 0x00CF92000000FFFF           /* 0x10: kernel data */
    .quad 0x00CFF2000000FFFF           /* 0x18: user data (sysret's SS) */
    .quad 0x00AFFA000000FFFF           /* 0x20: user code, 64-bit (sysret's CS) */
    .quad 0, 0                         /* 0x28: the TSS, filled in by the OS kernel */
gdt_end:
gdt_ptr32:
    .word gdt_end - gdt - 1
    .long gdt

    .section .boot.text, "ax"
    .code32
    .global _start
_start:
    cli
    mov %ebx, %esi                     /* the Multiboot information */

    xor %ecx, %ecx
1:  mov $0x200000, %eax
    mul %ecx
    or $0x83, %eax                     /* present, writable, 2 MiB */
    mov %eax, pd(,%ecx,8)
    inc %ecx
    cmp $512, %ecx
    jne 1b
    movl $(pd + 3), pdpt_low
    movl $(pd + 3), pdpt_direct
    movl $(pd + 3), pdpt_high + 510 * 8
    movl $(pdpt_low + 3), boot_pml4
    movl $(pdpt_direct + 3), boot_pml4 + 256 * 8
    movl $(pdpt_high + 3), boot_pml4 + 511 * 8

    mov $boot_pml4, %eax
    mov %eax, %cr3
    mov %cr4, %eax
    or $((1 << 5) | (3 << 9)), %eax    /* PAE, OSFXSR, OSXMMEXCPT */
    mov %eax, %cr4
    mov $0xC0000080, %ecx              /* EFER */
    rdmsr
    or $((1 << 8) | (1 << 11)), %eax   /* LME, NXE */
    wrmsr
    mov %cr0, %eax
    and $~(1 << 2), %eax               /* EM off: allow SSE */
    or $((1 << 31) | (1 << 16) | (1 << 1)), %eax   /* PG, WP (the kernel too faults writing a read-only page: copy-on-write), MP */
    mov %eax, %cr0

    lgdt gdt_ptr32
    ljmp $0x08, $long_mode

    .code64
long_mode:
    movabs $high, %rax
    jmp *%rax

    .section .text
high:
    lgdt gdt_ptr(%rip)                 /* the GDT at its kernel address */
    mov $0x10, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    mov %ax, %fs
    mov %ax, %gs
    movabs $stack_top, %rsp
    mov %esi, %edi                     /* kmain(the Multiboot information) */
    call kmain
2:  cli
    hlt
    jmp 2b

    .section .rodata
    .align 8
gdt_ptr:
    .word gdt_end - gdt - 1
    .quad gdt + KVMA

    .section .bss
    .align 16
stack_bottom:
    .skip 8 << 20                      /* 8 MiB stack */
    .global stack_top
stack_top:

    .section .note.GNU-stack, "", @progbits
