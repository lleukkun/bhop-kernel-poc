/* What the OS kernel (kernel/core) can't say in BunnyHopper on AArch64,
 * beyond boot.S's entry and exceptions: switching tasks, waiting for an
 * interrupt, the thread pointer, and the splash screen's logo.
 *
 * A program comes into the kernel through svc or an exception or interrupt
 * (boot.S: kexc, kirq), on the kernel stack of its task, with its frame at
 * the top of that stack (SP_EL1, as eret left it), and leaves the same
 * way. Tasks switch inside the kernel (switch_stack), never in the middle
 * of an entry or exit. */
    .text

/* switch_stack(save, sp) saves the callee-saved registers (x19-x30, and
 * d8-d15, the low halves of v8-v15) and the stack pointer at *save and
 * goes on with the task whose stack pointer is sp. A new task's stack is
 * made to return to exception_return, with the frame of its program
 * above (core_aarch64.bhop's switch_into). */
    .global switch_stack, set_kernel_stack, syscall_return_address, kernel_task_address, idle_wait
switch_stack:
    sub sp, sp, #160
    stp x19, x20, [sp, #0]
    stp x21, x22, [sp, #16]
    stp x23, x24, [sp, #32]
    stp x25, x26, [sp, #48]
    stp x27, x28, [sp, #64]
    stp x29, x30, [sp, #80]
    stp d8, d9, [sp, #96]
    stp d10, d11, [sp, #112]
    stp d12, d13, [sp, #128]
    stp d14, d15, [sp, #144]
    mov x2, sp
    str x2, [x0]
    mov sp, x1
    ldp x19, x20, [sp, #0]
    ldp x21, x22, [sp, #16]
    ldp x23, x24, [sp, #32]
    ldp x25, x26, [sp, #48]
    ldp x27, x28, [sp, #64]
    ldp x29, x30, [sp, #80]
    ldp d8, d9, [sp, #96]
    ldp d10, d11, [sp, #112]
    ldp d12, d13, [sp, #128]
    ldp d14, d15, [sp, #144]
    add sp, sp, #160
    ret

/* The stack an exception from EL0 comes in on is SP_EL1 as the last eret
 * left it: the top of the task's stack, its frame popped. Nothing to set. */
set_kernel_stack:
    ret

syscall_return_address:
    adrp x0, exception_return
    add x0, x0, :lo12:exception_return
    ret

/* A kernel task starts here, from switch_stack's ret: kernel_task (core)
 * runs and never returns. */
kernel_task_address:
    adrp x0, kernel_task_start
    add x0, x0, :lo12:kernel_task_start
    ret
kernel_task_start:
    bl kernel_task
1:  wfi
    b 1b

/* Until an interrupt, which is then taken: WFI wakes for one pending even
 * while they are masked, so none slips in between. */
idle_wait:
    wfi
    msr daifclr, #2
    isb
    msr daifset, #2
    ret

/* ---- the thread pointer ------------------------------------------------ */
    .global read_tpidr, write_tpidr
read_tpidr:
    mrs x0, tpidr_el0
    ret
write_tpidr:
    msr tpidr_el0, x0
    ret

/* ---- the splash screen's logo (assets/oslogo.png, by build.sh), the text
   screen's font (tools/psf2vga.py, by build.sh) ---- */
    .global splash_logo
splash_logo:
    adrp x0, oslogo
    add x0, x0, :lo12:oslogo
    ret

    .global console_font
console_font:
    adrp x0, font
    add x0, x0, :lo12:font
    ret

    .section .rodata
    .balign 16
oslogo:
    .incbin "build/oslogo.bgra"
    .balign 16
font:
    .incbin "build/arm64/font.vga"
