/* spin NAME [COUNT]: prints NAME and a count COUNT times (default 5),
 * busy for about 100 ms between lines without making a system call, so
 * only the timer can take the CPU from it: run two at once (spin a & spin
 * b) and their lines interleave. */
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

static long long now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000LL + t.tv_nsec / 1000000;
}

int main(int argc, char **argv) {
    const char *name = argc > 1 ? argv[1] : "spin";
    int count = argc > 2 ? atoi(argv[2]) : 5;
    volatile unsigned long sink = 0;
    for (int i = 1; i <= count; i++) {
        long long start = now_ms();
        unsigned long spins = 0;
        /* Busy work, checking the clock only now and then. */
        while (1) {
            for (int k = 0; k < 200000; k++) sink += k;
            spins++;
            if (now_ms() - start >= 100) break;
        }
        printf("%s %d (%lu rounds)\n", name, i, spins);
        fflush(stdout);
    }
    return 0;
}
