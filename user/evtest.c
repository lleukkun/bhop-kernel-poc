// evtest: what /dev/input/eventN says it is, then its events for a while.
#include <fcntl.h>
#include <linux/input.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int bit(const unsigned char *b, int k) { return (b[k / 8] >> (k % 8)) & 1; }

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "/dev/input/event0";
    int seconds = argc > 2 ? atoi(argv[2]) : 5;
    int fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) { perror(path); return 1; }
    char name[256] = "";
    int version = 0;
    struct input_id id;
    unsigned char ev[4] = {0}, keys[KEY_MAX / 8 + 1] = {0}, rel[REL_MAX / 8 + 1] = {0};
    ioctl(fd, EVIOCGVERSION, &version);
    ioctl(fd, EVIOCGID, &id);
    ioctl(fd, EVIOCGNAME(sizeof name), name);
    ioctl(fd, EVIOCGBIT(0, sizeof ev), ev);
    ioctl(fd, EVIOCGBIT(EV_KEY, sizeof keys), keys);
    ioctl(fd, EVIOCGBIT(EV_REL, sizeof rel), rel);
    int nkeys = 0;
    for (int k = 0; k < KEY_MAX; k++) nkeys += bit(keys, k);
    printf("evtest: %s \"%s\" version %x bus %x vendor %x product %x\n", path, name, version, id.bustype,
           id.vendor, id.product);
    printf("evtest: types%s%s%s%s, %d keys, a %d, left %d, rel x %d y %d wheel %d\n", bit(ev, EV_SYN) ? " syn" : "",
           bit(ev, EV_KEY) ? " key" : "", bit(ev, EV_REL) ? " rel" : "", bit(ev, EV_MSC) ? " msc" : "", nkeys,
           bit(keys, KEY_A), bit(keys, BTN_LEFT), bit(rel, REL_X), bit(rel, REL_Y), bit(rel, REL_WHEEL));
    fflush(stdout);
    struct pollfd p = {fd, POLLIN, 0};
    int remaining = seconds * 10, count = 0;
    while (remaining-- > 0) {
        if (poll(&p, 1, 100) <= 0) continue;
        struct input_event e[16];
        ssize_t n = read(fd, e, sizeof e);
        for (int k = 0; k < n / (ssize_t)sizeof e[0]; k++) {
            if (e[k].type == EV_SYN || e[k].type == EV_MSC) continue;
            printf("evtest: type %d code %d value %d\n", e[k].type, e[k].code, e[k].value);
            count++;
        }
        fflush(stdout);
    }
    printf("evtest: %d events\n", count);
    return 0;
}
