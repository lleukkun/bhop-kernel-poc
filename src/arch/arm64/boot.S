/* AArch64 entry, for a Raspberry Pi 4 or 5. The firmware (or QEMU's -M
 * raspi4b -kernel) loads the image at 0x80000 and starts it with the device
 * tree's address in x0. Every core may come here: all but core 0 park.
 *
 * Core 0 drops from EL3 or EL2 to EL1 and lays memory out as the PC's
 * kernel has it (x86/boot.S), with 48-bit addresses and 4 KiB pages, whose
 * four levels of tables are the same shape as x86-64's:
 *
 *   0x0000000000000000  identity (TTBR0), for this code; later the user
 *                       programs' half
 *   0xFFFF800000000000  the direct map (TTBR1): all of the first 512 GiB of
 *                       physical addresses, so RAM, the Pi 4's peripherals
 *                       at 0xFE000000 and the Pi 5's at 0x10_7C00_0000
 *   0xFFFFFFFF80000000  the kernel, linked there (linker.ld): the first GiB
 *
 * Normal, cached memory up to 16 GiB but for 0xFC000000..4 GiB (the Pi 4's
 * peripherals, by 2 MiB blocks); device memory above. Then it turns on the MMU, the caches and
 * the FP/SIMD unit, moves to the kernel's own addresses, zeroes .bss and
 * calls kmain(device tree) on a 1 MiB stack. The MMU matters early: with it
 * off, every access is to device memory, where an unaligned load faults.
 * Everything in .text.boot and .boot.data runs at its physical address. */

    .set KVMA, 0xFFFFFFFF80000000
    .set NORMAL, (1 << 0) | (1 << 2) | (3 << 8) | (1 << 10)            /* block, MAIR 1, inner shareable, accessed */
    .set DEVICE, (1 << 0) | (0 << 2) | (1 << 10) | (3 << 53)           /* block, MAIR 0, accessed, never executed */
    .set TABLE, 3

    .section .boot.data, "aw"
    .align 12
l0_low:     .skip 4096                 /* TTBR0 */
l0_high:    .skip 4096                 /* TTBR1 */
l1_phys:    .skip 4096                 /* 512 GiB of physical addresses, for both */
l1_kernel:  .skip 4096                 /* the top GiB but one: the kernel */
l2_3g:      .skip 4096                 /* 3..4 GiB, by 2 MiB */

    .section .text.boot, "ax"
    .global _start
_start:
    mrs x1, mpidr_el1
    and x1, x1, #0xFF
    cbz x1, 1f
park:
    wfe
    b park

1:  mov x19, x0                        /* the device tree */
    mrs x0, CurrentEL
    lsr x0, x0, #2
    cmp x0, #3
    b.ne 2f
    /* The secure side's part of the GIC, as a Pi 4's armstub does it before
     * the kernel: every interrupt in group 1 (non-secure), both groups on,
     * no priority masked. Only QEMU starts a kernel at EL3, so only a Pi 4;
     * and QEMU's GIC may have no security extensions (GICD_TYPER bit 10),
     * when there is one view of it and group 0 is the one to use. */
    mrs x1, midr_el1
    ubfx x1, x1, #4, #12
    cmp x1, #0xD08                     /* Cortex-A72 */
    b.ne 21f
    ldr x2, =0xFF841000                /* the distributor */
    ldr w4, [x2, #4]                   /* GICD_TYPER */
    tbz w4, #10, 21f
    mov w0, #3
    str w0, [x2]                       /* GICD_CTLR */
    and w4, w4, #31                    /* GICD_IGROUPRn: 32 interrupts each */
    add w4, w4, #1
    add x3, x2, #0x80
    mov w0, #-1
20: str w0, [x3], #4
    subs w4, w4, #1
    b.ne 20b
    ldr x2, =0xFF842000                /* the CPU interface */
    mov w0, #0x1E7
    str w0, [x2]                       /* GICC_CTLR */
    mov w0, #0xFF
    str w0, [x2, #4]                   /* GICC_PMR */
21:
    /* EL3 -> EL2: the lower levels are non-secure and AArch64, HVC allowed. */
    mov x0, #((1 << 0) | (3 << 4) | (1 << 8) | (1 << 10))
    msr scr_el3, x0
    mov x0, #0x3C9                     /* EL2h, interrupts masked */
    msr spsr_el3, x0
    adr x0, 2f
    msr elr_el3, x0
    eret

2:  mrs x0, CurrentEL
    lsr x0, x0, #2
    cmp x0, #2
    b.ne 3f
    /* EL2 -> EL1: EL1 is AArch64, reads the timer's counter, and touches
     * FP/SIMD without a trap to EL2. */
    mov x0, #(1 << 31)
    msr hcr_el2, x0
    mov x0, #3
    msr cnthctl_el2, x0
    msr cntvoff_el2, xzr
    mov x0, #0x33FF
    msr cptr_el2, x0
    msr hstr_el2, xzr
    ldr x0, =0x30D00800                /* SCTLR_EL1's reserved-one bits, MMU off */
    msr sctlr_el1, x0
    mov x0, #0x3C5                     /* EL1h, interrupts masked */
    msr spsr_el2, x0
    adr x0, 3f
    msr elr_el2, x0
    eret

3:  mov x0, #(3 << 20)                 /* CPACR_EL1.FPEN: FP/SIMD at EL0 and EL1 */
    msr cpacr_el1, x0
    isb

    /* 512 GiB of physical addresses by 1 GiB blocks, 3..4 GiB by 2 MiB:
     * normal memory up to 16 GiB (a Pi 4's or 5's RAM), device above (the
     * Pi 5's peripherals, PCIe's windows). */
    ldr x0, =l1_phys
    mov x1, #0
4:  lsl x2, x1, #30
    cmp x1, #16
    ldr x3, =NORMAL
    ldr x4, =DEVICE
    csel x3, x3, x4, lo
    orr x2, x2, x3
    str x2, [x0, x1, lsl #3]
    add x1, x1, #1
    cmp x1, #512
    b.ne 4b
    ldr x2, =l2_3g
    orr x2, x2, #TABLE
    str x2, [x0, #3 * 8]
    ldr x0, =l2_3g
    mov x1, #0
    mov x5, #0xC0000000
5:  lsl x2, x1, #21
    add x2, x2, x5
    ldr x3, =0xFC000000
    cmp x2, x3
    ldr x3, =NORMAL
    ldr x4, =DEVICE
    csel x3, x3, x4, lo
    orr x2, x2, x3
    str x2, [x0, x1, lsl #3]
    add x1, x1, #1
    cmp x1, #512
    b.ne 5b
    /* The kernel's GiB: physical 0..1 GiB at KVMA, entry 510 of 511's. */
    ldr x0, =l1_kernel
    ldr x2, =NORMAL
    str x2, [x0, #510 * 8]
    /* TTBR0: identity. TTBR1: the direct map (256) and the kernel (511). */
    ldr x2, =l1_phys
    orr x2, x2, #TABLE
    ldr x0, =l0_low
    str x2, [x0]
    ldr x0, =l0_high
    str x2, [x0, #256 * 8]
    ldr x2, =l1_kernel
    orr x2, x2, #TABLE
    str x2, [x0, #511 * 8]

    ldr x0, =0xFF00                    /* MAIR: 0 device nGnRnE, 1 normal write-back */
    msr mair_el1, x0
    /* TCR: 48-bit addresses both halves (T0SZ, T1SZ 16), 4 KiB granules,
     * walks cached and inner shareable, 40-bit physical. */
    ldr x0, =(16 | (1 << 8) | (1 << 10) | (3 << 12) | (16 << 16) | (1 << 24) | (1 << 26) | (3 << 28) | (2 << 30) | (2 << 32))
    msr tcr_el1, x0
    ldr x0, =l0_low
    msr ttbr0_el1, x0
    ldr x0, =l0_high
    msr ttbr1_el1, x0
    dsb ish
    tlbi vmalle1
    dsb ish
    isb
    /* The MMU, the data and instruction caches; and, as Linux has them, EL0
     * may clean and invalidate caches by address (UCI) and read CTR_EL0
     * (UCT), as JITs and gcc's __clear_cache do, zero by DC ZVA (DZE),
     * and wait with WFI and WFE without a trap (nTWI, nTWE). */
    mrs x0, sctlr_el1
    ldr x1, =((1 << 0) | (1 << 2) | (1 << 12) | (1 << 26) | (1 << 15) | (1 << 14) | (1 << 16) | (1 << 18))
    orr x0, x0, x1
    msr sctlr_el1, x0
    isb
    ldr x0, =high
    br x0

    .section .text
high:
    ldr x0, =vectors
    msr vbar_el1, x0
    ldr x0, =stack_top
    mov sp, x0
    ldr x0, =__bss_start
    ldr x1, =__bss_end
6:  cmp x0, x1
    b.hs 7f
    stp xzr, xzr, [x0], #16
    b 6b
7:  isb
    mov x0, x19
    bl kmain
8:  wfe
    b 8b

    /* Exceptions: 16 entries of 128 bytes. An IRQ
     * (entries 5 and 9: from EL1 and EL0) goes to kirq, a fault in the
     * kernel or a program's system call or fault (4 and 8) to kexc;
     * anything else says which and where, then stops. */
    .section .text
    .align 11
vectors:
    .irp n, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    .align 7
    .if \n == 4
    b sync_el1
    .elseif \n == 5
    b irq_el1
    .elseif \n == 8
    b sync_el0
    .elseif \n == 9
    b irq_el0
    .else
    mov x0, #\n
    mrs x1, esr_el1
    mrs x2, elr_el1
    mrs x3, far_el1
    b trap
    .endif
    .endr

    /* Everything the interrupted code may hold, in a frame on the kernel's
     * stack, as Linux's sigcontext has it from x0: x0-x30 (0-240), SP_EL0
     * (248), ELR (256) and SPSR (264); then a word for the kernel (272: a
     * system call's x0 as it came, for a restart), and the FP/SIMD
     * registers (288), which compiled code uses, with FPSR and FPCR (800). */
    .set FRAME, 36 * 8 + 32 * 16 + 16
    .global frame_size
    .set frame_size, FRAME
    .macro save_frame
    sub sp, sp, #FRAME
    stp x0, x1, [sp, #0]
    stp x2, x3, [sp, #16]
    stp x4, x5, [sp, #32]
    stp x6, x7, [sp, #48]
    stp x8, x9, [sp, #64]
    stp x10, x11, [sp, #80]
    stp x12, x13, [sp, #96]
    stp x14, x15, [sp, #112]
    stp x16, x17, [sp, #128]
    stp x18, x19, [sp, #144]
    stp x20, x21, [sp, #160]
    stp x22, x23, [sp, #176]
    stp x24, x25, [sp, #192]
    stp x26, x27, [sp, #208]
    stp x28, x29, [sp, #224]
    mrs x0, sp_el0
    stp x30, x0, [sp, #240]
    mrs x0, elr_el1
    mrs x1, spsr_el1
    stp x0, x1, [sp, #256]
    add x0, sp, #288
    stp q0, q1, [x0], #32
    stp q2, q3, [x0], #32
    stp q4, q5, [x0], #32
    stp q6, q7, [x0], #32
    stp q8, q9, [x0], #32
    stp q10, q11, [x0], #32
    stp q12, q13, [x0], #32
    stp q14, q15, [x0], #32
    stp q16, q17, [x0], #32
    stp q18, q19, [x0], #32
    stp q20, q21, [x0], #32
    stp q22, q23, [x0], #32
    stp q24, q25, [x0], #32
    stp q26, q27, [x0], #32
    stp q28, q29, [x0], #32
    stp q30, q31, [x0], #32
    mrs x1, fpsr
    mrs x2, fpcr
    stp x1, x2, [x0]
    .endm

    .macro restore_frame
    add x0, sp, #288
    ldp q0, q1, [x0], #32
    ldp q2, q3, [x0], #32
    ldp q4, q5, [x0], #32
    ldp q6, q7, [x0], #32
    ldp q8, q9, [x0], #32
    ldp q10, q11, [x0], #32
    ldp q12, q13, [x0], #32
    ldp q14, q15, [x0], #32
    ldp q16, q17, [x0], #32
    ldp q18, q19, [x0], #32
    ldp q20, q21, [x0], #32
    ldp q22, q23, [x0], #32
    ldp q24, q25, [x0], #32
    ldp q26, q27, [x0], #32
    ldp q28, q29, [x0], #32
    ldp q30, q31, [x0], #32
    ldp x1, x2, [x0]
    msr fpsr, x1
    msr fpcr, x2
    ldp x30, x0, [sp, #240]
    msr sp_el0, x0
    ldp x0, x1, [sp, #256]
    msr elr_el1, x0
    msr spsr_el1, x1
    ldp x0, x1, [sp, #0]
    ldp x2, x3, [sp, #16]
    ldp x4, x5, [sp, #32]
    ldp x6, x7, [sp, #48]
    ldp x8, x9, [sp, #64]
    ldp x10, x11, [sp, #80]
    ldp x12, x13, [sp, #96]
    ldp x14, x15, [sp, #112]
    ldp x16, x17, [sp, #128]
    ldp x18, x19, [sp, #144]
    ldp x20, x21, [sp, #160]
    ldp x22, x23, [sp, #176]
    ldp x24, x25, [sp, #192]
    ldp x26, x27, [sp, #208]
    ldp x28, x29, [sp, #224]
    add sp, sp, #FRAME
    eret
    .endm

    /* kirq(frame, from_user) and kexc(frame, from_user): an interrupt, and
     * a system call or fault, in the kernel (EL1) or in a program (EL0). */
irq_el1:
    save_frame
    mov x0, sp
    mov x1, #0
    bl kirq
    restore_frame

irq_el0:
    save_frame
    mov x0, sp
    mov x1, #1
    bl kirq
    restore_frame

sync_el1:
    save_frame
    mov x0, sp
    mov x1, #0
    bl kexc
    restore_frame

sync_el0:
    save_frame
    mov x0, sp
    mov x1, #1
    bl kexc
    .global exception_return
exception_return:                       /* also where a new task starts: its frame at sp */
    restore_frame

    .section .bss
    .align 16
stack_bottom:
    .skip 1 << 20
    .global stack_top
stack_top:
