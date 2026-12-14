/* The C side of the runtime, for every architecture: what the BunnyHopper
 * object calls that its runtime would normally supply, and what any
 * freestanding C or compiler-generated code may call. The architecture's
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

static void serial_dec(uint32_t n)
{
    char buf[11];
    int i = 0;
    do {
        buf[i++] = (char)('0' + n % 10);
        n /= 10;
    } while (n);
    while (i)
        con_put(buf[--i]);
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
    con_put(':');
    serial_dec(line);
    con_put(':');
    serial_dec(col);
    con_put('\n');
    qemu_exit(2);
}

/* Formatting (io.print, panic messages with values) needs the runtime. */
static _Noreturn void unsupported(const char *what)
{
    serial_puts("\nunsupported runtime call: ");
    serial_puts(what);
    con_put('\n');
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
