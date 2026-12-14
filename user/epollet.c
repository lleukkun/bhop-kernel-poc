// epollet: edge-triggered epoll as Linux has it, which mio (Rust's, in
// Firefox) counts on: each write to an eventfd, a pipe or a socket is an
// event of its own, even while what came before is still unread; with no
// write, there is none. For each, the events epoll_wait gives after a
// write, after another, and after none: "1 1 0".
#include <stdio.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/socket.h>
#include <unistd.h>

static int events(int ep) {
    struct epoll_event e[4];
    return epoll_wait(ep, e, 4, 0);
}

// A write, then the events: -1 if the write failed.
static int written(int ep, int wr, const void *buf, size_t len) {
    if (write(wr, buf, len) != (ssize_t)len) return -1;
    return events(ep);
}

static void check(const char *name, int rd, int wr, int eventfd_like) {
    int ep = epoll_create1(0);
    struct epoll_event e = {.events = EPOLLIN | EPOLLET, .data.fd = rd};
    epoll_ctl(ep, EPOLL_CTL_ADD, rd, &e);
    unsigned long long one = 1;
    const void *buf = eventfd_like ? (const void *)&one : (const void *)"x";
    size_t len = eventfd_like ? 8 : 1;
    int a = written(ep, wr, buf, len);
    int b = written(ep, wr, buf, len);
    int c = events(ep);
    printf(" %s %d %d %d", name, a, b, c);
    close(ep);
}

int main(void) {
    printf("epollet:");
    int efd = eventfd(0, EFD_NONBLOCK);
    check("eventfd", efd, efd, 1);
    int p[2];
    if (pipe(p) < 0) { perror("pipe"); return 1; }
    check("pipe", p[0], p[1], 0);
    int s[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, s) < 0) { perror("socketpair"); return 1; }
    check("socket", s[0], s[1], 0);
    printf("\n");
    return 0;
}
