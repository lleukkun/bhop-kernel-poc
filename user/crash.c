/* Misbehaves on purpose: crash null, crash div, crash ill, or crash deep
 * (a deep recursion, which grows the stack page by page and is fine). */
#include <stdio.h>
#include <string.h>

static int depth(int n)
{
    volatile char pad[1024];
    pad[0] = (char)n;
    return n == 0 ? 0 : depth(n - 1) + (pad[0] == (char)n);
}

int main(int argc, char **argv)
{
    const char *what = argc > 1 ? argv[1] : "null";
    if (!strcmp(what, "deep")) {
        printf("recursed %d times\n", depth(4000));
        return 0;
    }
    if (!strcmp(what, "div")) {
        volatile int n = 100, zero = 0;
        return n / zero;
    }
    if (!strcmp(what, "ill"))
        __builtin_trap();
    *(volatile int *)0 = 1;
    return 0;
}
