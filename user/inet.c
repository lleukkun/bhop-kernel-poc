// TCP and UDP over IPv4, on the loopback: connecting (blocking, not
// blocking, refused), accepting, data both ways, a few MiB through with
// its sum checked, half-closing, resets, epoll, UDP datagrams with their
// senders, errors, and netlink's routing family. One line each, "inet: ok ..." or "inet: FAIL ...".
// With an address as its argument (a.b.c.d:port), it fetches / from an
// HTTP server there instead, and says how many bytes came.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

static int failed;

static void check(int ok, const char *what) {
    printf("inet: %s %s\n", ok ? "ok" : "FAIL", what);
    if (!ok) {
        printf("inet:   (errno %d: %s)\n", errno, strerror(errno));
        failed = 1;
    }
    fflush(stdout);
}

static struct sockaddr_in loop_addr(int port) {
    struct sockaddr_in a = { 0 };
    a.sin_family = AF_INET;
    a.sin_port = htons(port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    return a;
}

// A listening socket on 127.0.0.1 and a port of the kernel's choosing.
static int listener(int *port) {
    int s = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a = loop_addr(0);
    if (bind(s, (struct sockaddr *)&a, sizeof a) < 0 || listen(s, 8) < 0) return -1;
    socklen_t l = sizeof a;
    getsockname(s, (struct sockaddr *)&a, &l);
    *port = ntohs(a.sin_port);
    return s;
}

static int connect_to(int port) {
    int c = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a = loop_addr(port);
    if (connect(c, (struct sockaddr *)&a, sizeof a) < 0) {
        close(c);
        return -1;
    }
    return c;
}

static ssize_t read_all(int fd, char *buf, size_t len) {
    size_t got = 0;
    while (got < len) {
        ssize_t n = read(fd, buf + got, len - got);
        if (n <= 0) return n < 0 ? n : (ssize_t)got;
        got += n;
    }
    return got;
}

static unsigned sum_of(const unsigned char *b, size_t n, unsigned s) {
    for (size_t i = 0; i < n; i++) s = s * 31 + b[i];
    return s;
}

static int fetch(const char *where) {
    char host[64];
    int port = 80;
    snprintf(host, sizeof host, "%s", where);
    char *colon = strchr(host, ':');
    if (colon) {
        *colon = 0;
        port = atoi(colon + 1);
    }
    int c = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in a = { 0 };
    a.sin_family = AF_INET;
    a.sin_port = htons(port);
    inet_pton(AF_INET, host, &a.sin_addr);
    if (connect(c, (struct sockaddr *)&a, sizeof a) < 0) {
        printf("inet: fetch: connect: %s\n", strerror(errno));
        return 1;
    }
    char req[128];
    int n = snprintf(req, sizeof req, "GET / HTTP/1.0\r\nHost: %s\r\n\r\n", host);
    write(c, req, n);
    static char buf[65536];
    size_t total = 0;
    unsigned s = 0;
    ssize_t r;
    while ((r = read(c, buf, sizeof buf)) > 0) {
        total += r;
        s = sum_of((unsigned char *)buf, r, s);
    }
    printf("inet: fetch: %zu bytes, sum %08x%s\n", total, s, r < 0 ? " (read failed)" : "");
    close(c);
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 1) return fetch(argv[1]);
    signal(SIGPIPE, SIG_IGN);

    // A connection, a message each way, the addresses.
    int port;
    int l = listener(&port);
    check(l >= 0 && port > 0, "listen on 127.0.0.1, a port of the kernel's");
    int c = connect_to(port);
    check(c >= 0, "connect (blocking)");
    struct sockaddr_in peer;
    socklen_t pl = sizeof peer;
    int a = accept4(l, (struct sockaddr *)&peer, &pl, SOCK_CLOEXEC);
    check(a >= 0 && peer.sin_family == AF_INET && peer.sin_addr.s_addr == htonl(INADDR_LOOPBACK), "accept, with the peer's address");
    struct sockaddr_in me, them;
    socklen_t ml = sizeof me, tl = sizeof them;
    getsockname(c, (struct sockaddr *)&me, &ml);
    getpeername(c, (struct sockaddr *)&them, &tl);
    check(ntohs(them.sin_port) == port && me.sin_port == peer.sin_port, "getsockname and getpeername agree with accept");
    check(write(c, "hello", 5) == 5, "write");
    char buf[64] = { 0 };
    check(read(a, buf, sizeof buf) == 5 && memcmp(buf, "hello", 5) == 0, "read what was written");
    check(send(a, "world!", 6, 0) == 6 && recv(c, buf, sizeof buf, 0) == 6 && memcmp(buf, "world!", 6) == 0, "and back");
    int nodelay = 1;
    check(setsockopt(c, IPPROTO_TCP, TCP_NODELAY, &nodelay, sizeof nodelay) == 0, "TCP_NODELAY");
    send(a, "peek", 4, 0);
    usleep(1000);
    int waiting = 0;
    ioctl(c, FIONREAD, &waiting);
    check(waiting == 4, "FIONREAD");
    check(recv(c, buf, 2, MSG_PEEK) == 2 && recv(c, buf, sizeof buf, 0) == 4 && memcmp(buf, "peek", 4) == 0, "MSG_PEEK leaves it");

    // The end: read gives 0, poll says so.
    close(a);
    struct pollfd p = { c, POLLIN | POLLRDHUP, 0 };
    check(poll(&p, 1, 2000) == 1 && (p.revents & POLLIN) && (p.revents & POLLRDHUP), "poll: the peer closed");
    check(read(c, buf, sizeof buf) == 0, "read: 0 at the end");
    close(c);

    // A few MiB one way, from a child, with their sum.
    pid_t kid = fork();
    if (kid == 0) {
        int s = connect_to(port);
        static unsigned char out[65536];
        unsigned sum = 0;
        for (int i = 0; i < 64; i++) {
            for (size_t k = 0; k < sizeof out; k++) out[k] = (unsigned char)(k * 7 + i);
            sum = sum_of(out, sizeof out, sum);
            if (write(s, out, sizeof out) != (ssize_t)sizeof out) _exit(2);
        }
        write(s, &sum, sizeof sum);
        close(s);
        _exit(0);
    }
    a = accept(l, NULL, NULL);
    static unsigned char in[65536 * 64 + 4];
    ssize_t got = read_all(a, (char *)in, sizeof in);
    unsigned want;
    memcpy(&want, in + 65536 * 64, 4);
    int status;
    waitpid(kid, &status, 0);
    check(got == (ssize_t)sizeof in && sum_of(in, 65536 * 64, 0) == want && WIFEXITED(status) && WEXITSTATUS(status) == 0,
          "4 MiB through, the sum right");
    close(a);

    // Half-closed: the client says it's done, then reads the answer.
    c = connect_to(port);
    a = accept(l, NULL, NULL);
    write(c, "question", 8);
    shutdown(c, SHUT_WR);
    got = read_all(a, buf, sizeof buf);
    check(got == 8 && memcmp(buf, "question", 8) == 0, "shutdown(SHUT_WR): the peer reads it all, then 0");
    check(write(a, "answer", 6) == 6, "the other way still open");
    close(a);
    got = read_all(c, buf, sizeof buf);
    check(got == 6 && memcmp(buf, "answer", 6) == 0, "and the answer comes back");
    close(c);

    // Closed with something unread: a reset, and writing then fails.
    c = connect_to(port);
    a = accept(l, NULL, NULL);
    write(c, "unread", 6);
    usleep(10000);
    close(a);
    usleep(10000);
    ssize_t w = 0;
    for (int i = 0; i < 4 && w >= 0; i++) w = send(c, "x", 1, MSG_NOSIGNAL);
    check(w < 0 && (errno == ECONNRESET || errno == EPIPE), "a reset: send fails (ECONNRESET or EPIPE)");
    close(c);

    // Not blocking: EINPROGRESS, then POLLOUT and SO_ERROR 0.
    c = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
    struct sockaddr_in to = loop_addr(port);
    int r = connect(c, (struct sockaddr *)&to, sizeof to);
    check(r == 0 || errno == EINPROGRESS, "connect not blocking: EINPROGRESS");
    p = (struct pollfd){ c, POLLOUT, 0 };
    int err = -1;
    socklen_t el = sizeof err;
    check(poll(&p, 1, 2000) == 1 && (p.revents & POLLOUT) && getsockopt(c, SOL_SOCKET, SO_ERROR, &err, &el) == 0 && err == 0,
          "then POLLOUT, and SO_ERROR 0");
    check(read(c, buf, sizeof buf) < 0 && errno == EAGAIN, "read not blocking: EAGAIN");
    a = accept(l, NULL, NULL);
    close(a);
    close(c);

    // Refused: blocking and not.
    close(l);
    c = socket(AF_INET, SOCK_STREAM, 0);
    r = connect(c, (struct sockaddr *)&to, sizeof to);
    check(r < 0 && errno == ECONNREFUSED, "connect to a closed port: ECONNREFUSED");
    close(c);
    c = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
    connect(c, (struct sockaddr *)&to, sizeof to);
    p = (struct pollfd){ c, POLLOUT, 0 };
    poll(&p, 1, 2000);
    err = 0;
    getsockopt(c, SOL_SOCKET, SO_ERROR, &err, &el);
    check((p.revents & (POLLOUT | POLLERR)) && err == ECONNREFUSED, "not blocking: POLLERR, SO_ERROR ECONNREFUSED");
    close(c);

    // The port taken.
    l = listener(&port);
    int l2 = socket(AF_INET, SOCK_STREAM, 0);
    struct sockaddr_in same = loop_addr(port);
    check(bind(l2, (struct sockaddr *)&same, sizeof same) < 0 && errno == EADDRINUSE, "bind to a port listened on: EADDRINUSE");
    close(l2);

    // epoll: a connection to accept, then data.
    int ep = epoll_create1(0);
    struct epoll_event ev = { .events = EPOLLIN, .data.fd = l };
    epoll_ctl(ep, EPOLL_CTL_ADD, l, &ev);
    c = connect_to(port);
    struct epoll_event got_ev[4];
    check(epoll_wait(ep, got_ev, 4, 2000) == 1 && got_ev[0].data.fd == l, "epoll: the listener readable");
    a = accept(l, NULL, NULL);
    ev = (struct epoll_event){ .events = EPOLLIN, .data.fd = a };
    epoll_ctl(ep, EPOLL_CTL_ADD, a, &ev);
    write(c, "e", 1);
    check(epoll_wait(ep, got_ev, 4, 2000) == 1 && got_ev[0].data.fd == a, "epoll: data to read");
    close(ep);
    close(a);
    close(c);
    close(l);

    // UDP: datagrams with their senders.
    int u1 = socket(AF_INET, SOCK_DGRAM, 0);
    int u2 = socket(AF_INET, SOCK_DGRAM, 0);
    struct sockaddr_in ua = loop_addr(0);
    bind(u1, (struct sockaddr *)&ua, sizeof ua);
    socklen_t ul = sizeof ua;
    getsockname(u1, (struct sockaddr *)&ua, &ul);
    check(sendto(u2, "dgram", 5, 0, (struct sockaddr *)&ua, sizeof ua) == 5, "UDP sendto");
    struct sockaddr_in from;
    socklen_t fl = sizeof from;
    memset(buf, 0, sizeof buf);
    ioctl(u1, FIONREAD, &waiting);
    check(waiting == 5, "UDP FIONREAD: the next datagram's length");
    check(recvfrom(u1, buf, sizeof buf, 0, (struct sockaddr *)&from, &fl) == 5 && memcmp(buf, "dgram", 5) == 0, "UDP recvfrom");
    struct sockaddr_in u2a;
    socklen_t u2l = sizeof u2a;
    getsockname(u2, (struct sockaddr *)&u2a, &u2l);
    check(from.sin_port == u2a.sin_port && from.sin_addr.s_addr == htonl(INADDR_LOOPBACK), "with the sender's address");
    sendto(u2, "one", 3, 0, (struct sockaddr *)&ua, sizeof ua);
    sendto(u2, "two", 3, 0, (struct sockaddr *)&ua, sizeof ua);
    char b1[8] = { 0 }, b2[8] = { 0 };
    recv(u1, b1, 2, 0);
    recv(u1, b2, sizeof b2, 0);
    check(memcmp(b1, "on", 2) == 0 && memcmp(b2, "two", 3) == 0, "datagrams kept apart (a short read drops the rest)");
    connect(u2, (struct sockaddr *)&ua, sizeof ua);
    check(send(u2, "conn", 4, 0) == 4 && recv(u1, buf, sizeof buf, 0) == 4, "UDP connected: send");
    close(u1);
    send(u2, "nobody", 6, 0);
    usleep(10000);
    check(recv(u2, buf, sizeof buf, MSG_DONTWAIT) < 0 && errno == ECONNREFUSED, "to a closed port: ECONNREFUSED (ICMP)");
    close(u2);

    // Netlink's routing family: the links dumped, ending with NLMSG_DONE;
    // a request it doesn't serve answered with NLMSG_ERROR, EOPNOTSUPP.
    static char nb[4096];
    int nl = socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_ROUTE);
    struct { struct nlmsghdr h; struct rtgenmsg g; } req;
    memset(&req, 0, sizeof req);
    req.h.nlmsg_len = sizeof req;
    req.h.nlmsg_type = RTM_GETLINK;
    req.h.nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
    req.h.nlmsg_seq = 1;
    req.g.rtgen_family = AF_UNSPEC;
    send(nl, &req, sizeof req, 0);
    int n = recv(nl, nb, sizeof nb, 0);
    int links = 0, done = 0;
    for (struct nlmsghdr *h = (struct nlmsghdr *)nb; n > 0 && NLMSG_OK(h, (unsigned)n); h = NLMSG_NEXT(h, n)) {
        if (h->nlmsg_type == RTM_NEWLINK) links++;
        if (h->nlmsg_type == NLMSG_DONE) done = 1;
    }
    check(nl >= 0 && links >= 1 && done, "netlink: links dumped, then NLMSG_DONE");
    req.h.nlmsg_flags = NLM_F_REQUEST;
    req.h.nlmsg_seq = 2;
    send(nl, &req, sizeof req, 0);
    n = recv(nl, nb, sizeof nb, 0);
    struct nlmsghdr *e = (struct nlmsghdr *)nb;
    check(n >= (int)NLMSG_LENGTH(sizeof(struct nlmsgerr)) && e->nlmsg_type == NLMSG_ERROR && e->nlmsg_seq == 2
              && ((struct nlmsgerr *)NLMSG_DATA(e))->error == -EOPNOTSUPP,
          "netlink: a request it doesn't serve: NLMSG_ERROR EOPNOTSUPP");
    close(nl);

    printf("inet: %s\n", failed ? "FAILED" : "all ok");
    return failed;
}
