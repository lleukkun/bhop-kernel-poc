/* Reads lines until end of file (Ctrl-D) and prints them in capitals. */
#include <ctype.h>
#include <stdio.h>

int main(void)
{
    char line[256];
    int n = 0;
    fputs("type lines, Ctrl-D to stop\n", stderr);
    while (fgets(line, sizeof line, stdin)) {
        for (char *p = line; *p; p++)
            *p = (char)toupper((unsigned char)*p);
        fputs(line, stdout);
        n++;
    }
    printf("%d lines\n", n);
    return 0;
}
