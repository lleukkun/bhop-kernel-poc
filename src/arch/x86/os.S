/* What the OS kernel (os.bhop) can't say in BunnyHopper: privileged
 * instructions, and the entry points the CPU jumps to.
 *
 * A program comes into the kernel through `syscall` (syscall_entry ->
 * ksyscall), a CPU exception or an interrupt (isr_N -> kexception), on the
 * kernel stack of its task, and leaves the same way. Tasks switch inside
 * the kernel (switch_stack), never in the middle of an entry or exit. */

    .section .text
    .code64

/* ---- instructions ------------------------------------------------------ */

    .global read_cr2, read_cr3, write_cr3, wrmsr, rdmsr, ltr, lidt, cpu_relax
read_cr2:   mov %cr2, %rax; ret
read_cr3:   mov %cr3, %rax; ret
write_cr3:  mov %rdi, %cr3; ret
wrmsr:                                 /* wrmsr(msr, value) */
    mov %edi, %ecx
    mov %rsi, %rax
    mov %rsi, %rdx
    shr $32, %rdx
    wrmsr
    ret
rdmsr:                                 /* rdmsr(msr) */
    mov %edi, %ecx
    rdmsr
    shl $32, %rdx
    or %rdx, %rax
    ret
ltr:        ltr %di; ret
lidt:                                  /* lidt(base, limit) */
    sub $16, %rsp
    mov %si, (%rsp)
    mov %rdi, 2(%rsp)
    lidt (%rsp)
    add $16, %rsp
    ret
cpu_relax:  pause; ret

    .global tss_address, idt_address, gdt_address, isr_address, syscall_entry_address, kernel_end
tss_address:    lea tss(%rip), %rax; ret
idt_address:    lea idt(%rip), %rax; ret
gdt_address:    movabs $gdt + 0xFFFFFFFF80000000, %rax; ret
isr_address:    lea isr_table(%rip), %rax; mov (%rax,%rdi,8), %rax; ret
syscall_entry_address: lea syscall_entry(%rip), %rax; ret
kernel_end:     mov $_bss_end_phys, %eax; ret        /* physical */

/* ---- switching tasks --------------------------------------------------- */

/* Each task has its own kernel stack. switch_stack(save, rsp) saves the
 * callee-saved registers and the stack pointer at *save and goes on with
 * the task whose stack pointer is rsp, as zsos's doContextSwitch did: the
 * caller-saved registers, SSE included, are the caller's to keep, and the
 * program's own registers and FPU state are on its stack already
 * (syscall_entry, isr_common). A new task's stack is made to return to
 * syscall_return, with the frame of the program to start above. */
    .global switch_stack, set_kernel_stack, syscall_return_address, idle_wait, kernel_task_address
switch_stack:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rsp, (%rdi)
    mov %rsi, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

set_kernel_stack:                      /* the stack for syscall and, as RSP0, for interrupts from ring 3 */
    mov %rdi, kernel_rsp(%rip)
    mov %rdi, tss + 4(%rip)
    ret

syscall_return_address: lea syscall_return(%rip), %rax; ret

/* A kernel task starts here, from switch_stack's ret, its stack 16-byte
 * aligned: kernel_task (os.bhop) runs and never returns. */
kernel_task_address: lea kernel_task_start(%rip), %rax; ret
kernel_task_start:
    call kernel_task
1:  hlt
    jmp 1b

idle_wait:                             /* until an interrupt: sti's shadow keeps it from slipping in before hlt */
    sti
    hlt
    cli
    ret

/* ---- syscall ----------------------------------------------------------- */

/* The frame ksyscall gets, from its pointer up (os.bhop's SysFrame):
 * r15 r14 r13 r12 rbp rbx r9 r8 r10 rdx rsi rdi rax rip rflags rsp.
 * Linux preserves every register but rax, rcx and r11, the SSE ones
 * included, so those are saved too (BunnyHopper code uses them). */
syscall_entry:
    mov %rsp, user_rsp(%rip)
    mov kernel_rsp(%rip), %rsp
    push user_rsp(%rip)
    push %r11
    push %rcx
    push %rax
    push %rdi
    push %rsi
    push %rdx
    push %r10
    push %r8
    push %r9
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    sub $520, %rsp                     /* 16 pushes left it 8 off 16-byte alignment */
    fxsave64 (%rsp)
    lea 520(%rsp), %rdi
    call ksyscall
syscall_return:
    cmpb $0, full_return(%rip)
    jne full_syscall_return
    fxrstor64 (%rsp)
    add $520, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    pop %r9
    pop %r8
    pop %r10
    pop %rdx
    pop %rsi
    pop %rdi
    pop %rax
    pop %rcx
    pop %r11
    pop %rsp
    sysretq

/* rt_sigreturn, or a signal handler started from it: every register as
 * the frame says, rcx and r11 too (set_full_return), so through iretq. */
full_syscall_return:
    movb $0, full_return(%rip)
    fxrstor64 (%rsp)
    add $520, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    pop %r9
    pop %r8
    pop %r10
    pop %rdx
    pop %rsi
    pop %rdi
    pop %rax
    pop %rcx                           /* rip */
    mov %rcx, iret_rip(%rip)
    pop %rcx                           /* rflags */
    mov %rcx, iret_rflags(%rip)
    pop %rcx                           /* rsp */
    push $0x1b                         /* ss */
    push %rcx
    push iret_rflags(%rip)
    push $0x23                         /* cs */
    push iret_rip(%rip)
    mov full_rcx(%rip), %rcx
    mov full_r11(%rip), %r11
    iretq

    .global set_full_return
set_full_return:
    mov %rdi, full_rcx(%rip)
    mov %rsi, full_r11(%rip)
    movb $1, full_return(%rip)
    ret

/* ---- exceptions -------------------------------------------------------- */

/* The frame kexception gets (os.bhop's IntFrame): r15 .. rax as pushed
 * below, then vector, error code, and what the CPU pushed: rip cs rflags
 * rsp ss. It returns if the fault was dealt with (a stack page added). */
    .macro isr n
isr\n:
    .if !(\n == 8 || (\n >= 10 && \n <= 14) || \n == 17 || \n == 21 || \n == 29 || \n == 30)
    push $0                            /* no error code from the CPU */
    .endif
    push $\n
    jmp isr_common
    .endm

    .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63
    isr \n
    .endr

isr_common:
    cld
    push %rax
    push %rbx
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    push %rbp
    push %r8
    push %r9
    push %r10
    push %r11
    push %r12
    push %r13
    push %r14
    push %r15
    mov %rsp, %rbx
    and $-16, %rsp
    sub $512, %rsp
    fxsave64 (%rsp)
    mov %rbx, %rdi
    call kexception
    fxrstor64 (%rsp)
    mov %rbx, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %r11
    pop %r10
    pop %r9
    pop %r8
    pop %rbp
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rbx
    pop %rax
    add $16, %rsp                      /* vector, error code */
    iretq

    .global splash_logo
splash_logo:                            /* its address */
    lea oslogo(%rip), %rax
    ret

    .section .rodata
    .align 8
isr_table:
    .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63
    .quad isr\n
    .endr

    /* The splash screen's logo (assets/oslogo.png, by build.sh): width,
       height, then 0x00RRGGBB a pixel. */
    .align 16
oslogo:
    .incbin "build/oslogo.bgra"

    .section .bss
    .align 4096
idt:        .skip 4096
tss:        .skip 104
    .align 8
kernel_rsp: .skip 8
user_rsp:   .skip 8
full_rcx:   .skip 8
full_r11:   .skip 8
iret_rip:   .skip 8
iret_rflags: .skip 8
full_return: .skip 8

    .section .note.GNU-stack, "", @progbits
