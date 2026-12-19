/* The C side of the freestanding runtime, for every architecture: the panic
 * hooks and standard memory routines that freestanding BunnyHopper code
 * (--target=*-none) or compiler-generated code may call. The architecture's
 * shims.c gives it con_put (the serial line) and qemu_exit. */
#include <stddef.h>
#include <stdint.h>

void con_put(char c);
_Noreturn void qemu_exit(uint8_t code);

static void serial_puts(const char *s)
{
    while (*s)
        con_put(*s++);
}

static void serial_dec(uint64_t n)
{
    char buf[20];
    int i = 0;
    do {
        buf[i++] = (char)('0' + n % 10);
        n /= 10;
    } while (n);
    while (i)
        con_put(buf[--i]);
}

_Noreturn void bhop_panic(const char *kind, const char *msg, const char *file, uint32_t line, uint32_t col)
{
    serial_puts("\nKERNEL PANIC [");
    serial_puts(kind);
    serial_puts("]: ");
    serial_puts(msg);
    serial_puts("\n  at ");
    serial_puts(file);
    con_put(':');
    serial_dec(line);
    con_put(':');
    serial_dec(col);
    con_put('\n');
    qemu_exit(2);
}

_Noreturn void bhop_panic_index(uint64_t index, uint64_t len, const char *file, uint32_t line, uint32_t col)
{
    serial_puts("\nKERNEL PANIC [index-out-of-bounds]: index ");
    serial_dec(index);
    serial_puts(" out of bounds for length ");
    serial_dec(len);
    serial_puts("\n  at ");
    serial_puts(file);
    con_put(':');
    serial_dec(line);
    con_put(':');
    serial_dec(col);
    con_put('\n');
    qemu_exit(2);
}

_Noreturn void bhop_panic_slice(uint64_t start, uint64_t end, uint64_t len, const char *file, uint32_t line, uint32_t col)
{
    serial_puts("\nKERNEL PANIC [index-out-of-bounds]: slice ");
    serial_dec(start);
    serial_puts("..");
    serial_dec(end);
    serial_puts(" out of bounds for length ");
    serial_dec(len);
    serial_puts("\n  at ");
    serial_puts(file);
    con_put(':');
    serial_dec(line);
    con_put(':');
    serial_dec(col);
    con_put('\n');
    qemu_exit(2);
}

_Noreturn void bhop_panic_str(const char *msg, uint64_t len, const char *file, uint32_t line, uint32_t col)
{
    serial_puts("\nKERNEL PANIC [panic]: ");
    for (uint64_t i = 0; i < len; i++)
        con_put(msg[i]);
    serial_puts("\n  at ");
    serial_puts(file);
    con_put(':');
    serial_dec(line);
    con_put(':');
    serial_dec(col);
    con_put('\n');
    qemu_exit(2);
}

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
