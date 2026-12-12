/* Prints its arguments and environment, allocates (brk and mmap), and
 * exits with status 3. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/utsname.h>

extern char **environ;

int main(int argc, char **argv)
{
    struct utsname u;
    uname(&u);
#ifdef __GLIBC__
    const char *kind = "dynamically linked glibc";
#else
    const char *kind = "static musl";
#endif
    printf("Hello from a %s program on %s %s (%s)!\n", kind, u.sysname, u.release, u.machine);
    for (int i = 0; i < argc; i++)
        printf("  argv[%d] = \"%s\"\n", i, argv[i]);
    for (char **e = environ; *e; e++)
        printf("  env: %s\n", *e);

    size_t small = 0;
    for (int i = 0; i < 1000; i++) {           /* the brk heap */
        char *p = malloc(100 + i);
        memset(p, i, 100 + i);
        small += 100 + i;
    }
    char *big = malloc(8 << 20);               /* mmap */
    memset(big, 1, 8 << 20);
    long sum = 0;
    for (size_t i = 0; i < (8 << 20); i += 4096)
        sum += big[i];
    free(big);
    printf("allocated %zu bytes in 1000 blocks, and 8 MiB (%ld pages touched)\n", small, sum);
    return 3;
}
