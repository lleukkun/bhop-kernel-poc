/* What the BunnyHopper object needs on AArch64 that the language can't
 * express: system registers, QEMU's semihosting exit, and the serial line
 * for ../runtime.c and for exceptions. Compiled freestanding. */
#include <stddef.h>
#include <stdint.h>

void con_put(char c);
_Noreturn void qemu_exit(uint8_t code);

uint64_t read_midr(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, midr_el1" : "=r"(v));
    return v;
}

uint64_t read_cntvct(void)
{
    uint64_t v;
    __asm__ volatile("isb; mrs %0, cntvct_el0" : "=r"(v));
    return v;
}

uint64_t read_cntfrq(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(v));
    return v;
}

/* Interrupts on and off, waiting for one, and the EL1 virtual timer: it
 * raises PPI 27 when its count down reaches zero (CTL bit 0 on, bit 1, the
 * mask, off). */
void irq_on(void) { __asm__ volatile("msr daifclr, #2" ::: "memory"); }
void irq_off(void) { __asm__ volatile("msr daifset, #2" ::: "memory"); }
void wait_irq(void) { __asm__ volatile("wfi" ::: "memory"); }

void timer_start(uint64_t ticks)
{
    __asm__ volatile("msr cntv_tval_el0, %0; msr cntv_ctl_el0, %1; isb" : : "r"(ticks), "r"((uint64_t)1));
}

void timer_stop(void) { __asm__ volatile("msr cntv_ctl_el0, xzr; isb"); }

/* The PL011 machine_aarch64.bhop has set up; nothing before it does. */
static volatile uint32_t *uart;

void con_use(uintptr_t base) { uart = (volatile uint32_t *)base; }

void con_put(char c)
{
    if (!uart)
        return;
    if (c == '\n')
        con_put('\r');
    while (uart[0x18 / 4] & (1 << 5)) {
    }
    uart[0] = (uint8_t)c;
}

/* Semihosting's SYS_EXIT (0x18) with ADP_Stopped_ApplicationExit and the
 * status (code << 1) | 1, as isa-debug-exit gives on x86; QEMU takes it with
 * -semihosting. A board without a debugger takes the hlt as an undefined
 * instruction: trap() sees `exiting` and parks the core instead. */
static volatile int exiting;

static _Noreturn void park(void)
{
    for (;;)
        __asm__ volatile("msr daifset, #0xf; wfe");
}

_Noreturn void qemu_exit(uint8_t code)
{
    static uint64_t block[2];
    if (exiting)
        park();
    exiting = 1;
    block[0] = 0x20026;
    block[1] = ((uint64_t)code << 1) | 1;
    register uint64_t x0 __asm__("x0") = 0x18;
    register uint64_t x1 __asm__("x1") = (uint64_t)block;
    __asm__ volatile("hlt #0xf000" : : "r"(x0), "r"(x1) : "memory");
    park();
}

static void puts_(const char *s)
{
    while (*s)
        con_put(*s++);
}

static void hex(uint64_t v)
{
    puts_("0x");
    for (int i = 60; i >= 0; i -= 4)
        con_put("0123456789abcdef"[(v >> i) & 15]);
}

/* From boot.S's vectors: which of the 16, and the syndrome, the faulting
 * instruction's address and the faulting data address. */
_Noreturn void trap(uint64_t which, uint64_t esr, uint64_t elr, uint64_t far)
{
    if (exiting)
        park();
    static const char *const from[] = { "EL1 with SP_EL0", "EL1", "EL0, AArch64", "EL0, AArch32" };
    static const char *const kind[] = { "synchronous", "IRQ", "FIQ", "SError" };
    puts_("\nKERNEL TRAP: ");
    puts_(kind[which & 3]);
    puts_(" from ");
    puts_(from[which >> 2]);
    puts_("\n  ESR ");
    hex(esr);
    puts_("  ELR ");
    hex(elr);
    puts_("  FAR ");
    hex(far);
    con_put('\n');
    qemu_exit(4);
}

/* boot.S's IRQ entry calls kirq(); a kernel that never turns interrupts on
 * (kernel.bhop) has none of its own, and gets this. */
__attribute__((weak)) void kirq(void)
{
    puts_("\nKERNEL TRAP: an IRQ, with no kirq to take it\n");
    qemu_exit(4);
}

/* For mm_aarch64.bhop: the address space's tables. A new or changed entry
 * is made visible to the table walker (DSB); TTBR0 changes and changed
 * entries forget old translations (TLBI, no ASIDs yet). */
uint64_t read_ttbr0(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, ttbr0_el1" : "=r"(v));
    return v;
}

uint64_t read_ttbr1(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, ttbr1_el1" : "=r"(v));
    return v;
}

void tlb_flush(void) { __asm__ volatile("dsb ishst; tlbi vmalle1; dsb ish; isb" ::: "memory"); }

void write_ttbr0(uint64_t root)
{
    __asm__ volatile("dsb ishst; msr ttbr0_el1, %0; isb" : : "r"(root) : "memory");
    tlb_flush();
}

void pte_sync(void) { __asm__ volatile("dsb ishst" ::: "memory"); }

/* What was written at va..va+len made visible to instruction fetches:
 * cleaned to the point of unification line by line, then those lines
 * dropped from the instruction cache (CTR_EL0 gives both lines' sizes). */
void sync_icache(uint64_t va, uint64_t len)
{
    uint64_t ctr;
    __asm__ volatile("mrs %0, ctr_el0" : "=r"(ctr));
    uint64_t dline = 4ull << ((ctr >> 16) & 15), iline = 4ull << (ctr & 15);
    uint64_t end = va + len;
    for (uint64_t a = va & ~(dline - 1); a < end; a += dline)
        __asm__ volatile("dc cvau, %0" : : "r"(a) : "memory");
    __asm__ volatile("dsb ish" ::: "memory");
    for (uint64_t a = va & ~(iline - 1); a < end; a += iline)
        __asm__ volatile("ic ivau, %0" : : "r"(a) : "memory");
    __asm__ volatile("dsb ish; isb" ::: "memory");
}

/* A program at EL0: start it at pc with its stack at sp, interrupts
 * masked (for now). The kernel's stack is where this was called from: its
 * system calls and faults come back to kexc() on it. */
_Noreturn void enter_user(uint64_t pc, uint64_t sp)
{
    __asm__ volatile("msr sp_el0, %1; msr elr_el1, %0; msr spsr_el1, %2; eret"
                     : : "r"(pc), "r"(sp), "r"((uint64_t)0x3C0) : "memory");
    __builtin_unreachable();
}

uint64_t read_esr(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, esr_el1" : "=r"(v));
    return v;
}

uint64_t read_far(void)
{
    uint64_t v;
    __asm__ volatile("mrs %0, far_el1" : "=r"(v));
    return v;
}

/* Where the kernel's image ends, physically (linker.ld). */
extern char __bss_end[];
uint64_t kernel_end(void) { return (uint64_t)__bss_end - 0xFFFFFFFF80000000ULL; }

/* Cleans and invalidates [va, va + len) from the data cache to memory, for
 * what another bus master (the VideoCore's mailbox) reads or writes. */
void dcache_flush(uint64_t va, uint64_t len)
{
    for (uint64_t a = va & ~63ULL; a < va + len; a += 64)
        __asm__ volatile("dc civac, %0" : : "r"(a) : "memory");
    __asm__ volatile("dsb sy" ::: "memory");
}

/* A kernel with no programs (kernel.bhop) takes none of their exceptions,
 * and expects none of its own. */
__attribute__((weak)) void kexc(uint64_t frame, int from_user)
{
    puts_(from_user ? "\nKERNEL TRAP: an exception from EL0, with no kexc to take it\n"
                    : "\nKERNEL TRAP: an exception in the kernel at ");
    if (!from_user) {
        hex(((uint64_t *)frame)[32]);
        puts_("\n");
    }
    qemu_exit(4);
}

/* x86's port I/O, for the drivers that probe the PC's legacy devices (the
 * IDE channels, PCI's configuration ports, VGA's registers): AArch64 has
 * no I/O space, so they find what an empty bus gives, all ones, and give
 * up. Writes go nowhere. */
void outb(uint16_t port, uint8_t value) { (void)port; (void)value; }
uint8_t inb(uint16_t port) { (void)port; return 0xFF; }
void outl(uint16_t port, uint32_t value) { (void)port; (void)value; }
uint32_t inl(uint16_t port) { (void)port; return 0xFFFFFFFF; }

void ins16(uint16_t port, uint64_t buf, uint64_t count)
{
    (void)port;
    for (uint64_t i = 0; i < count; i++)
        ((uint16_t *)buf)[i] = 0xFFFF;
}

void outs16(uint16_t port, uint64_t buf, uint64_t count) { (void)port; (void)buf; (void)count; }

/* vga's time stamp counter, for its PIT calibration (never asked here):
 * the generic timer's count. */
uint64_t rdtsc(void) { return read_cntvct(); }
