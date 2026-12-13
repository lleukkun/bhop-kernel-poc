// What Wayland needs of the kernel besides files: Unix sockets (a pair,
// and a named one listened on), open files passed over them, shared memory
// in a memfd seen by two processes, eventfd, timerfd and signalfd, all
// waited for with epoll. One line each, "unix: ok ..." or "unix: FAIL ...".
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/timerfd.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// musl's CMSG_NXTHDR compares signed with unsigned.
#pragma GCC diagnostic ignored "-Wsign-compare"

static int failed;

static void check(int ok, const char *what) {
    printf("unix: %s %s\n", ok ? "ok" : "FAIL", what);
    if (!ok) failed = 1;
}

static int send_fd(int s, int fd, const char *text) {
    char ctrl[CMSG_SPACE(sizeof(int))];
    struct iovec iov = { (void *)text, strlen(text) };
    struct msghdr m = { 0 };
    m.msg_iov = &iov;
    m.msg_iovlen = 1;
    m.msg_control = ctrl;
    m.msg_controllen = sizeof ctrl;
    struct cmsghdr *c = CMSG_FIRSTHDR(&m);
    c->cmsg_level = SOL_SOCKET;
    c->cmsg_type = SCM_RIGHTS;
    c->cmsg_len = CMSG_LEN(sizeof(int));
    memcpy(CMSG_DATA(c), &fd, sizeof fd);
    return sendmsg(s, &m, 0);
}

// The text into buf, and the descriptor that came with it, or -1.
static int recv_fd(int s, char *buf, size_t len, ssize_t *got) {
    char ctrl[CMSG_SPACE(sizeof(int))];
    struct iovec iov = { buf, len };
    struct msghdr m = { 0 };
    m.msg_iov = &iov;
    m.msg_iovlen = 1;
    m.msg_control = ctrl;
    m.msg_controllen = sizeof ctrl;
    *got = recvmsg(s, &m, MSG_CMSG_CLOEXEC);
    int fd = -1;
    for (struct cmsghdr *c = CMSG_FIRSTHDR(&m); c; c = CMSG_NXTHDR(&m, c)) {
        if (c->cmsg_level == SOL_SOCKET && c->cmsg_type == SCM_RIGHTS) memcpy(&fd, CMSG_DATA(c), sizeof fd);
    }
    return fd;
}

int main(void) {
    char buf[64];
    ssize_t n;

    // A pair: bytes both ways, then the end of file when one closes.
    int sv[2];
    check(socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, sv) == 0, "socketpair");
    check(write(sv[0], "hello", 5) == 5 && read(sv[1], buf, sizeof buf) == 5 && memcmp(buf, "hello", 5) == 0, "pair: bytes");

    // A memfd, sized, mapped shared, passed over the pair and mapped again:
    // one page under two addresses, and in a child.
    int mfd = memfd_create("wl_shm", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    check(mfd >= 0 && ftruncate(mfd, 8192) == 0, "memfd_create, ftruncate");
    check(fcntl(mfd, F_ADD_SEALS, F_SEAL_SHRINK) == 0, "F_ADD_SEALS");
    char *a = mmap(0, 8192, PROT_READ | PROT_WRITE, MAP_SHARED, mfd, 0);
    check(a != MAP_FAILED, "mmap MAP_SHARED");
    strcpy(a + 4096, "from a");
    check(send_fd(sv[0], mfd, "fd") == 2, "sendmsg SCM_RIGHTS");
    int got_fd = recv_fd(sv[1], buf, sizeof buf, &n);
    check(n == 2 && got_fd >= 0 && got_fd != mfd, "recvmsg SCM_RIGHTS");
    char *b = mmap(0, 8192, PROT_READ | PROT_WRITE, MAP_SHARED, got_fd, 0);
    check(b != MAP_FAILED && strcmp(b + 4096, "from a") == 0, "the passed memfd: the same pages");
    strcpy(b, "from b");
    check(strcmp(a, "from b") == 0, "written through one mapping, seen through the other");
    pid_t child = fork();
    if (child == 0) {
        strcpy(a + 100, "from the child");
        _exit(0);
    }
    waitpid(child, 0, 0);
    check(strcmp(b + 100, "from the child") == 0, "MAP_SHARED: a child's writes seen");
    struct stat st;
    check(fstat(got_fd, &st) == 0 && st.st_size == 8192, "fstat of the memfd");
    munmap(a, 8192);
    munmap(b, 8192);
    close(mfd);
    close(got_fd);
    close(sv[0]);
    check(read(sv[1], buf, sizeof buf) == 0, "pair: end of file after close");
    signal(SIGPIPE, SIG_IGN);
    check(write(sv[1], "x", 1) == -1 && errno == EPIPE, "pair: EPIPE writing to a closed peer");
    close(sv[1]);

    // A named socket: bind, listen, connect, accept, SO_PEERCRED.
    const char *path = "/tmp/unix-test-0";
    mkdir("/tmp", 0777);
    unlink(path);
    int l = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    struct sockaddr_un addr = { .sun_family = AF_UNIX };
    strcpy(addr.sun_path, path);
    check(l >= 0 && bind(l, (struct sockaddr *)&addr, sizeof addr) == 0, "bind");
    check(stat(path, &st) == 0 && S_ISSOCK(st.st_mode), "the name: a socket");
    check(listen(l, 128) == 0, "listen");
    child = fork();
    if (child == 0) {
        int c = socket(AF_UNIX, SOCK_STREAM, 0);
        if (connect(c, (struct sockaddr *)&addr, sizeof addr) != 0) _exit(1);
        write(c, "ping", 4);
        char r[8];
        _exit(read(c, r, sizeof r) == 4 && memcmp(r, "pong", 4) == 0 ? 0 : 2);
    }
    int c = accept4(l, 0, 0, SOCK_CLOEXEC);
    check(c >= 0, "accept4");
    struct ucred cred;
    socklen_t cl = sizeof cred;
    check(getsockopt(c, SOL_SOCKET, SO_PEERCRED, &cred, &cl) == 0 && cred.pid == child, "SO_PEERCRED: the client's pid");
    check(read(c, buf, sizeof buf) == 4 && memcmp(buf, "ping", 4) == 0, "server reads");
    write(c, "pong", 4);
    int status;
    waitpid(child, &status, 0);
    check(WIFEXITED(status) && WEXITSTATUS(status) == 0, "client reads the answer");
    close(c);
    close(l);
    struct sockaddr_un none = { .sun_family = AF_UNIX };
    strcpy(none.sun_path, "/tmp/nobody-here");
    int d = socket(AF_UNIX, SOCK_STREAM, 0);
    check(connect(d, (struct sockaddr *)&none, sizeof none) == -1 && errno == ENOENT, "connect to no name: ENOENT");
    check(connect(d, (struct sockaddr *)&addr, sizeof addr) == -1 && errno == ECONNREFUSED, "connect when closed: ECONNREFUSED");
    close(d);
    check(unlink(path) == 0, "unlink the name");

    // eventfd, timerfd and signalfd, through one epoll.
    int ep = epoll_create1(EPOLL_CLOEXEC);
    int ev = eventfd(0, EFD_CLOEXEC | EFD_NONBLOCK);
    int tm = timerfd_create(CLOCK_MONOTONIC, TFD_CLOEXEC | TFD_NONBLOCK);
    sigset_t mask;
    sigemptyset(&mask);
    sigaddset(&mask, SIGCHLD);
    sigaddset(&mask, SIGUSR1);
    sigprocmask(SIG_BLOCK, &mask, 0);
    int sf = signalfd(-1, &mask, SFD_CLOEXEC | SFD_NONBLOCK);
    check(ep >= 0 && ev >= 0 && tm >= 0 && sf >= 0, "epoll, eventfd, timerfd, signalfd");
    struct epoll_event e = { .events = EPOLLIN };
    e.data.fd = ev; epoll_ctl(ep, EPOLL_CTL_ADD, ev, &e);
    e.data.fd = tm; epoll_ctl(ep, EPOLL_CTL_ADD, tm, &e);
    e.data.fd = sf; epoll_ctl(ep, EPOLL_CTL_ADD, sf, &e);
    struct epoll_event out[4];
    check(epoll_wait(ep, out, 4, 0) == 0, "nothing ready yet");
    uint64_t v = 3;
    write(ev, &v, 8);
    check(epoll_wait(ep, out, 4, 0) == 1 && out[0].data.fd == ev, "eventfd ready");
    check(read(ev, &v, 8) == 8 && v == 3, "eventfd read: 3");
    check(read(ev, &v, 8) == -1 && errno == EAGAIN, "eventfd then empty");
    struct itimerspec its = { .it_value = { 0, 50 * 1000000 } };
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    timerfd_settime(tm, 0, &its, 0);
    int k = epoll_wait(ep, out, 4, 2000);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    long ms = (t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000;
    check(k == 1 && out[0].data.fd == tm && ms >= 45 && ms < 1000, "timerfd: woken after 50 ms");
    check(read(tm, &v, 8) == 8 && v == 1, "timerfd read: 1 expiry");
    child = fork();
    if (child == 0) _exit(7);
    k = epoll_wait(ep, out, 4, 2000);
    struct signalfd_siginfo si;
    check(k == 1 && out[0].data.fd == sf && read(sf, &si, sizeof si) == sizeof si && si.ssi_signo == SIGCHLD,
          "signalfd: SIGCHLD from an exiting child");
    waitpid(child, 0, 0);
    kill(getpid(), SIGUSR1);
    check(read(sf, &si, sizeof si) == sizeof si && si.ssi_signo == SIGUSR1, "signalfd: SIGUSR1, blocked, not fatal");

    // mremap: what Wayland's shared memory pools need (the compositor
    // grows its mapping of a client's memfd), and realloc of big blocks.
    char *m = mmap(0, 3 * 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    memset(m, 'a', 3 * 4096);
    char *m2 = mremap(m, 3 * 4096, 4096, 0);
    check(m2 == m && m[4095] == 'a', "mremap: smaller, where it was");
    char *blocker = mmap(m + 4096, 4096, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);
    check(mremap(m, 4096, 8 * 4096, 0) == MAP_FAILED && errno == ENOMEM, "mremap: no room, may not move: ENOMEM");
    m2 = mremap(m, 4096, 8 * 4096, MREMAP_MAYMOVE);
    check(m2 != MAP_FAILED && m2 != m && m2[0] == 'a' && m2[4095] == 'a' && m2[8 * 4096 - 1] == 0,
          "mremap: moved to grow, its pages with it, the rest zeros");
    munmap(blocker, 4096);
    int pool = memfd_create("pool", MFD_CLOEXEC);
    ftruncate(pool, 4096);
    char *pa = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, pool, 0);
    close(pool);                                            // the mapping keeps the file
    pool = -1;
    strcpy(pa, "first page");
    char *pc = mmap(0, 4096, PROT_READ, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);   // what follows: taken
    (void)pc;
    char *pb = mremap(pa, 4096, 3 * 4096, MREMAP_MAYMOVE);
    check(pb != MAP_FAILED && strcmp(pb, "first page") == 0, "mremap: a shared memfd mapping grown, the fd closed");
    strcpy(pb + 2 * 4096, "third page");
    char *pd = mremap(pb, 3 * 4096, 3 * 4096, MREMAP_MAYMOVE | MREMAP_FIXED, pc + 64 * 4096);
    check(pd == pc + 64 * 4096 && strcmp(pd + 2 * 4096, "third page") == 0, "mremap: MREMAP_FIXED, the file's pages there");
    munmap(pd, 3 * 4096);
    munmap(m2, 8 * 4096);

    printf("unix: %s\n", failed ? "some FAILED" : "all ok");
    return failed;
}
