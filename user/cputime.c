// cputime: checks that the kernel counts CPU time. It spins 0.3 s in its
// own code (user time) and reads /dev/zero for 0.3 s (system time), runs
// a thread that spins 0.2 s and a child that spins 0.4 s, and sleeps
// 0.3 s, which counts for nothing; then checks what getrusage, times,
// clock_gettime's CPU clocks, wait4's rusage and /proc/self/stat say,
// each to 0.1 s. Prints "cputime: ok WHAT" or "cputime: FAIL WHAT ...",
// then "cputime: all ok" if all were.
#define _GNU_SOURCE                                     // RUSAGE_THREAD
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/times.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int failed;

static double now(clockid_t c) {
    struct timespec ts;
    clock_gettime(c, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}

static double tv(struct timeval t) { return t.tv_sec + t.tv_usec / 1e6; }

static void near(const char *what, double got, double want) {
    if (got > want - 0.1 && got < want + 0.1) {
        printf("cputime: ok %s\n", what);
    } else {
        printf("cputime: FAIL %s: %.3f s, not %.3f\n", what, got, want);
        failed = 1;
    }
}

// Spins in the program for s seconds of its thread's CPU time.
static volatile unsigned long sink;
static void spin(double s) {
    double end = now(CLOCK_THREAD_CPUTIME_ID) + s;
    while (now(CLOCK_THREAD_CPUTIME_ID) < end) {
        for (int i = 0; i < 100000; i++) sink += i;
    }
}

static void *thread_spin(void *arg) {
    (void)arg;
    spin(0.2);
    return NULL;
}

int main(void) {
    // In the program: user time.
    double wall0 = now(CLOCK_MONOTONIC);
    spin(0.3);
    // In the kernel: system time, copying zeros.
    int fd = open("/dev/zero", O_RDONLY);
    static char buf[1 << 16];
    double end = now(CLOCK_MONOTONIC) + 0.3;
    while (now(CLOCK_MONOTONIC) < end) {
        if (read(fd, buf, sizeof buf) < 0) { perror("read"); return 1; }
    }
    close(fd);
    // Asleep: nothing.
    usleep(300000);
    struct rusage ru;
    getrusage(RUSAGE_SELF, &ru);
    double user0 = tv(ru.ru_utime), sys0 = tv(ru.ru_stime);
    near("getrusage: user time, 0.3 s", user0, 0.3);
    near("getrusage: system time, 0.3 s", sys0, 0.3);
    near("CLOCK_PROCESS_CPUTIME_ID: both", now(CLOCK_PROCESS_CPUTIME_ID), user0 + sys0);
    near("the wall clock: 0.9 s", now(CLOCK_MONOTONIC) - wall0, 0.9);

    // A thread's time is the process's too.
    pthread_t t;
    pthread_create(&t, NULL, thread_spin, NULL);
    pthread_join(t, NULL);
    getrusage(RUSAGE_SELF, &ru);
    near("a thread's 0.2 s, the process's", tv(ru.ru_utime) - user0, 0.2);
    getrusage(RUSAGE_THREAD, &ru);
    near("RUSAGE_THREAD: the main thread's own", tv(ru.ru_utime), user0);

    // A child's, once waited for.
    getrusage(RUSAGE_CHILDREN, &ru);
    near("RUSAGE_CHILDREN: none yet", tv(ru.ru_utime) + tv(ru.ru_stime), 0);
    pid_t pid = fork();
    if (pid == 0) {
        spin(0.4);
        _exit(0);
    }
    int status;
    struct rusage child;
    wait4(pid, &status, 0, &child);
    near("wait4: the child's 0.4 s", tv(child.ru_utime), 0.4);
    getrusage(RUSAGE_CHILDREN, &ru);
    near("RUSAGE_CHILDREN: the child's 0.4 s", tv(ru.ru_utime), 0.4);
    struct tms tm;
    times(&tm);
    long hz = sysconf(_SC_CLK_TCK);
    near("times: the child's", (double)tm.tms_cutime / hz, tv(ru.ru_utime));
    near("times: the process's", (double)tm.tms_utime / hz, user0 + 0.2);

    // /proc/self/stat: utime, fields 14 on.
    FILE *f = fopen("/proc/self/stat", "r");
    char line[1024] = "";
    if (f == NULL || fgets(line, sizeof line, f) == NULL) { perror("/proc/self/stat"); return 1; }
    fclose(f);
    char *p = strrchr(line, ')');
    unsigned long ut = 0, cut = 0;
    if (p == NULL || sscanf(p + 2, "%*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %lu %*u %lu", &ut, &cut) != 2) {
        printf("cputime: FAIL /proc/self/stat: %s", line);
        failed = 1;
    } else {
        near("/proc/self/stat: utime", (double)ut / hz, user0 + 0.2);
        near("/proc/self/stat: cutime", (double)cut / hz, 0.4);
    }
    if (!failed) printf("cputime: all ok\n");
    return failed;
}
