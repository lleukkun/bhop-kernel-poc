/* glibc's view of the network, through the kernel's netlink: the
 * interfaces' IPv4 addresses (getifaddrs: RTM_GETLINK and RTM_GETADDR),
 * then each name given looked up with getaddrinfo and AI_ADDRCONFIG,
 * which asks netlink which address families the machine has.
 * Prints "ifaddr: NAME ADDRESS" and "resolve: NAME ADDRESS" lines, or
 * "resolve: NAME: ERROR". */
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>

int main(int argc, char **argv) {
    struct ifaddrs *ifs, *i;
    if (getifaddrs(&ifs) != 0) {
        perror("ifaddr: getifaddrs");
        return 1;
    }
    for (i = ifs; i; i = i->ifa_next) {
        char b[64];
        if (i->ifa_addr && i->ifa_addr->sa_family == AF_INET) {
            inet_ntop(AF_INET, &((struct sockaddr_in *)i->ifa_addr)->sin_addr, b, sizeof b);
            printf("ifaddr: %s %s\n", i->ifa_name, b);
        }
    }
    freeifaddrs(ifs);

    int status = 0;
    for (int k = 1; k < argc; k++) {
        struct addrinfo hints, *res, *p;
        memset(&hints, 0, sizeof hints);
        hints.ai_socktype = SOCK_STREAM;
        hints.ai_flags = AI_ADDRCONFIG;
        int r = getaddrinfo(argv[k], "80", &hints, &res);
        if (r != 0) {
            printf("resolve: %s: %s\n", argv[k], gai_strerror(r));
            status = 1;
            continue;
        }
        for (p = res; p; p = p->ai_next) {
            char b[64];
            const void *a = p->ai_family == AF_INET
                ? (const void *)&((struct sockaddr_in *)p->ai_addr)->sin_addr
                : (const void *)&((struct sockaddr_in6 *)p->ai_addr)->sin6_addr;
            printf("resolve: %s %s\n", argv[k], inet_ntop(p->ai_family, a, b, sizeof b));
        }
        freeaddrinfo(res);
    }
    return status;
}
