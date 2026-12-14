/* Everything the BunnyHopper object needs that the language can't express
 * or that its runtime would normally supply. Compiled freestanding. */
#include <stddef.h>
#include <stdint.h>

/* Privileged instructions: BunnyHopper has no inline assembly. */
void outb(uint16_t port, uint8_t value) { __asm__ volatile("outb %0, %1" : : "a"(value), "Nd"(port)); }
uint8_t inb(uint16_t port)
{
    uint8_t v;
    __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}
void outw(uint16_t port, uint16_t value) { __asm__ volatile("outw %0, %1" : : "a"(value), "Nd"(port)); }
uint16_t inw(uint16_t port)
{
    uint16_t v;
    __asm__ volatile("inw %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}
void outl(uint16_t port, uint32_t value) { __asm__ volatile("outl %0, %1" : : "a"(value), "Nd"(port)); }
uint32_t inl(uint16_t port)
{
    uint32_t v;
    __asm__ volatile("inl %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}
/* count 16-bit words from or to a port: an ATA sector is 256 of them. */
void ins16(uint16_t port, uint64_t buf, uint64_t count)
{
    __asm__ volatile("rep insw" : "+D"(buf), "+c"(count) : "d"(port) : "memory");
}
void outs16(uint16_t port, uint64_t buf, uint64_t count)
{
    __asm__ volatile("rep outsw" : "+S"(buf), "+c"(count) : "d"(port) : "memory");
}
uint64_t rdtsc(void)
{
    uint32_t lo, hi;
    __asm__ volatile("rdtsc" : "=a"(lo), "=d"(hi));
    return ((uint64_t)hi << 32) | lo;
}

/* QEMU's isa-debug-exit device: the exit status is (code << 1) | 1. */
_Noreturn void qemu_exit(uint8_t code)
{
    outb(0xf4, code);
    for (;;)
        __asm__ volatile("cli; hlt");
}

static void serial_put(char c)
{
    while ((inb(0x3F8 + 5) & 0x20) == 0) {
    }
    outb(0x3F8, (uint8_t)c);
}

static void serial_puts(const char *s)
{
    while (*s)
        serial_put(*s++);
}

static void serial_dec(uint32_t n)
{
    char buf[11];
    int i = 0;
    do {
        buf[i++] = (char)('0' + n % 10);
        n /= 10;
    } while (n);
    while (i)
        serial_put(buf[--i]);
}

/* Runtime entry points the object refers to. @export wraps each call in
 * enter/leave to attach a foreign thread; a kernel has no threads to attach. */
int bhop_export_enter(void) { return 0; }
void bhop_export_leave(int token) { (void)token; }

_Noreturn void bhop_panic(const char *kind, const char *msg, const char *file, uint32_t line, uint32_t col)
{
    serial_puts("\nKERNEL PANIC [");
    serial_puts(kind);
    serial_puts("]: ");
    serial_puts(msg);
    serial_puts("\n  at ");
    serial_puts(file);
    serial_put(':');
    serial_dec(line);
    serial_put(':');
    serial_dec(col);
    serial_put('\n');
    qemu_exit(2);
}

/* Formatting (io.print, panic messages with values) needs the runtime. */
static _Noreturn void unsupported(const char *what)
{
    serial_puts("\nunsupported runtime call: ");
    serial_puts(what);
    serial_put('\n');
    qemu_exit(3);
}
void bhop_fmt_print(void) { unsupported("bhop_fmt_print"); }
void bhop_fmt_u128(void) { unsupported("bhop_fmt_u128"); }
void bhop_fmt_write(void) { unsupported("bhop_fmt_write"); }

/* Heap and string-buffer entry points. kmain never allocates, but every
 * function of an imported module is in the object (no dead-code removal),
 * and pkg/digest's hex() and Hasher.finish() allocate. */
void bhop_buf_resize(void) { unsupported("bhop_buf_resize"); }
void bhop_buf_free(void) { unsupported("bhop_buf_free"); }
void bhop_str_part(void) { unsupported("bhop_str_part"); }
void bhop_str_take_bytes(void) { unsupported("bhop_str_take_bytes"); }
void bhop_str_release_buf(void) { unsupported("bhop_str_release_buf"); }
void bhop_scalar_offset(void) { unsupported("bhop_scalar_offset"); }

/* What any freestanding C or compiler-generated code may call. */
void *memcpy(void *d, const void *s, size_t n)
{
    uint8_t *dp = d;
    const uint8_t *sp = s;
    while (n--)
        *dp++ = *sp++;
    return d;
}
void *memmove(void *d, const void *s, size_t n)
{
    uint8_t *dp = d;
    const uint8_t *sp = s;
    if (dp < sp)
        while (n--)
            *dp++ = *sp++;
    else
        while (n--)
            dp[n] = sp[n];
    return d;
}
void *memset(void *d, int c, size_t n)
{
    uint8_t *dp = d;
    while (n--)
        *dp++ = (uint8_t)c;
    return d;
}
int memcmp(const void *a, const void *b, size_t n)
{
    const uint8_t *x = a, *y = b;
    for (; n; n--, x++, y++)
        if (*x != *y)
            return *x - *y;
    return 0;
}
