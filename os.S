/* What the OS kernel (os.bhop) can't say in BunnyHopper: privileged
 * instructions, and the entry points the CPU jumps to.
 *
 * One user program runs at a time. enter_user saves the kernel's
 * callee-saved registers and stack pointer, switches to the program's page
 * tables and drops to ring 3. The program comes back through `syscall`
 * (syscall_entry -> ksyscall) or a CPU exception (isr_N -> kexception),
 * both on the kernel stack just below enter_user's frame; when it is
 * finished, user_exit restores the kernel's page tables and stack and
 * returns its status from enter_user. A child of clone starts the same
 * way, from a copy of its parent's registers (resume_user), below the
 * parent's system call. */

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

/* ---- into and out of user mode ----------------------------------------- */

/* Programs nest: a parent's system call (clone) runs its child until the
 * child ends. So entering a program saves the kernel stack, page tables
 * and RSP0 of the one it interrupts, and user_exit brings them back. The
 * frame below keeps kernel_rsp 8 off 16-byte alignment, as syscall_entry
 * expects. */
    .macro enter_frame
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    push kernel_rsp(%rip)
    push kernel_cr3(%rip)
    push tss + 4(%rip)
    sub $8, %rsp
    mov %rsp, kernel_rsp(%rip)
    mov %rsp, tss + 4(%rip)            /* RSP0: the stack for exceptions from ring 3 */
    mov %cr3, %rax
    mov %rax, kernel_cr3(%rip)
    mov %rdx, %cr3
    .endm

    .global enter_user, resume_user, user_exit
enter_user:                            /* enter_user(rip, rsp, cr3) -> status */
    enter_frame
    push $0x1B                         /* SS: user data */
    push %rsi                          /* RSP */
    push $0x002                        /* RFLAGS: interrupts stay off */
    push $0x23                         /* CS: user code */
    push %rdi                          /* RIP */
    xor %eax, %eax                     /* no kernel values reach the program */
    xor %ebx, %ebx
    xor %ecx, %ecx
    xor %edx, %edx
    xor %esi, %esi
    xor %edi, %edi
    xor %ebp, %ebp
    xor %r8d, %r8d
    xor %r9d, %r9d
    xor %r10d, %r10d
    xor %r11d, %r11d
    xor %r12d, %r12d
    xor %r13d, %r13d
    xor %r14d, %r14d
    xor %r15d, %r15d
    iretq

/* resume_user(frame, fx, cr3) -> status: a program with the registers of
 * a SysFrame and the FPU and SSE state saved at fx, as a child of clone
 * starts. */
resume_user:
    enter_frame
    fxrstor64 (%rsi)
    push $0x1B
    push 15*8(%rdi)                    /* rsp */
    push 14*8(%rdi)                    /* rflags */
    push $0x23
    push 13*8(%rdi)                    /* rip */
    mov 0*8(%rdi), %r15
    mov 1*8(%rdi), %r14
    mov 2*8(%rdi), %r13
    mov 3*8(%rdi), %r12
    mov 4*8(%rdi), %rbp
    mov 5*8(%rdi), %rbx
    mov 6*8(%rdi), %r9
    mov 7*8(%rdi), %r8
    mov 8*8(%rdi), %r10
    mov 9*8(%rdi), %rdx
    mov 10*8(%rdi), %rsi
    mov 12*8(%rdi), %rax
    mov 13*8(%rdi), %rcx               /* what syscall leaves in rcx and r11 */
    mov 14*8(%rdi), %r11
    mov 11*8(%rdi), %rdi
    iretq

user_exit:                             /* user_exit(status): never returns */
    mov %rdi, %rax
    mov kernel_cr3(%rip), %rcx
    mov %rcx, %cr3
    mov kernel_rsp(%rip), %rsp
    add $8, %rsp
    pop tss + 4(%rip)
    pop kernel_cr3(%rip)
    pop kernel_rsp(%rip)
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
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

    .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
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

    .section .rodata
    .align 8
isr_table:
    .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
    .quad isr\n
    .endr

    .section .bss
    .align 4096
idt:        .skip 4096
tss:        .skip 104
    .align 8
kernel_rsp: .skip 8
kernel_cr3: .skip 8
user_rsp:   .skip 8

    .section .note.GNU-stack, "", @progbits
