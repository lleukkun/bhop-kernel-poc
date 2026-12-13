// pty: pseudo-terminals as a terminal emulator uses them (weston-terminal):
// /dev/ptmx and /dev/pts/N, the line discipline between them (canonical
// lines, echo, \n as \r\n, Ctrl-C to the foreground process group, raw
// mode), the window size and SIGWINCH, a hang-up each way, and a shell in
// one (forkpty). Prints "pty: ok ..." for each check, "pty: all ok" at the end.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pty.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

static int failed;

static void check(int ok, const char *what) {
    printf("pty: %s %s\n", ok ? "ok" : "FAILED", what);
    fflush(stdout);
    if (!ok) failed = 1;
}

// What fd has within ms milliseconds, NUL-terminated (at most len - 1 bytes).
static int drain(int fd, char *buf, int len, int ms) {
    int n = 0;
    struct pollfd p = {fd, POLLIN, 0};
    while (n < len - 1 && poll(&p, 1, ms) > 0) {
        ssize_t r = read(fd, buf + n, len - 1 - n);
        if (r <= 0) break;
        n += r;
    }
    buf[n] = 0;
    return n;
}

static volatile sig_atomic_t got;
static void on_signal(int sig) { got = sig; }

int main(void) {
    char buf[256];
    int m = posix_openpt(O_RDWR | O_NOCTTY);
    check(m >= 0, "posix_openpt");
    check(grantpt(m) == 0 && unlockpt(m) == 0, "grantpt, unlockpt");
    char *name = ptsname(m);
    check(name && strncmp(name, "/dev/pts/", 9) == 0, "ptsname: /dev/pts/N");
    struct stat st;
    check(stat(name, &st) == 0 && S_ISCHR(st.st_mode) && major(st.st_rdev) == 136, "its node: char 136, N");
    int s = open(name, O_RDWR | O_NOCTTY);
    check(s >= 0 && isatty(s) && isatty(m), "the slave opened; both are terminals");

    write(m, "hello\r", 6);
    ssize_t r = read(s, buf, sizeof buf);
    check(r == 6 && memcmp(buf, "hello\n", 6) == 0, "typed: a line, \\r as \\n");
    drain(m, buf, sizeof buf, 100);
    check(strcmp(buf, "hello\r\n") == 0, "echoed to the master, \\r\\n");
    write(m, "abc\x7f" "d\x15xy\r", 9);
    r = read(s, buf, sizeof buf);
    check(r == 3 && memcmp(buf, "xy\n", 3) == 0, "erase and kill");
    drain(m, buf, sizeof buf, 100);
    write(s, "a\nb", 3);
    drain(m, buf, sizeof buf, 100);
    check(strcmp(buf, "a\r\nb") == 0, "written to the slave: \\n as \\r\\n");

    struct termios t;
    tcgetattr(s, &t);
    cfmakeraw(&t);
    tcsetattr(s, TCSANOW, &t);
    write(m, "\x03q\r", 3);
    r = read(s, buf, sizeof buf);
    check(r == 3 && memcmp(buf, "\x03q\r", 3) == 0, "raw: every byte as it is, no echo");
    check(drain(m, buf, sizeof buf, 100) == 0, "raw: nothing echoed");

    struct winsize ws = {.ws_row = 40, .ws_col = 100};
    ioctl(m, TIOCSWINSZ, &ws);
    struct winsize w2;
    check(ioctl(s, TIOCGWINSZ, &w2) == 0 && w2.ws_row == 40 && w2.ws_col == 100, "window size, set by the master");
    close(s);

    // A child in its own session, the terminal its own: Ctrl-C and SIGWINCH.
    pid_t child = fork();
    if (child == 0) {
        setsid();
        int c = open(name, O_RDWR);                         // a session leader's first terminal
        signal(SIGINT, on_signal);
        signal(SIGWINCH, on_signal);
        pid_t pg = 0;
        ioctl(c, TIOCGPGRP, &pg);
        write(c, pg == getpid() ? "ctty\n" : "noctty\n", pg == getpid() ? 5 : 7);
        int fd = open("/dev/tty", O_RDWR);
        write(c, fd >= 0 ? "devtty\n" : "nodevtty\n", fd >= 0 ? 7 : 9);
        for (int k = 0; k < 2; k++) {
            while (!got) pause();
            write(c, got == SIGINT ? "SIGINT\n" : "SIGWINCH\n", got == SIGINT ? 7 : 9);
            got = 0;
        }
        _exit(0);
    }
    usleep(300000);
    tcgetattr(m, &t);
    t.c_lflag |= ISIG | ICANON | ECHO;
    t.c_iflag |= ICRNL;
    t.c_oflag |= OPOST | ONLCR;
    tcsetattr(m, TCSANOW, &t);
    drain(m, buf, sizeof buf, 300);
    check(strstr(buf, "ctty") && !strstr(buf, "noctty"), "a session leader's first terminal: its controlling one");
    check(strstr(buf, "devtty") && !strstr(buf, "nodevtty"), "/dev/tty: the session's terminal");
    write(m, "\x03", 1);
    drain(m, buf, sizeof buf, 300);
    check(strstr(buf, "SIGINT") != 0, "Ctrl-C: SIGINT to the foreground process group");
    ws.ws_col = 120;
    ioctl(m, TIOCSWINSZ, &ws);
    drain(m, buf, sizeof buf, 300);
    check(strstr(buf, "SIGWINCH") != 0, "a new window size: SIGWINCH");
    int status;
    waitpid(child, &status, 0);
    r = read(m, buf, sizeof buf);
    check(r == -1 && errno == EIO, "the slave's last close: EIO for the master");
    close(m);
    check(access(name, F_OK) == -1, "both sides closed: its node gone");

    // A shell in one, as weston-terminal has it.
    int fm;
    child = forkpty(&fm, 0, 0, 0);
    if (child == 0) {
        execl("/bin/ash", "ash", (char *)0);
        _exit(127);
    }
    write(fm, "echo $((6*7))x; exit\r", 21);
    char out[1024];
    drain(fm, out, sizeof out, 2000);
    check(strstr(out, "42x\r\n") != 0, "forkpty: ash in it, its output");
    waitpid(child, &status, 0);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 0, "the shell exits");
    close(fm);

    // The master's last close: the slave hung up.
    m = posix_openpt(O_RDWR | O_NOCTTY);
    unlockpt(m);
    s = open(ptsname(m), O_RDWR | O_NOCTTY);
    close(m);
    check(read(s, buf, sizeof buf) == 0 && write(s, "x", 1) == -1 && errno == EIO,
          "the master's last close: end of file and EIO for the slave");
    close(s);

    printf("pty: %s\n", failed ? "some FAILED" : "all ok");
    return failed;
}
