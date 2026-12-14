// tone: a sine wave on /dev/dsp (OSS), to hear the sound card and to test
// it: tone [HZ [SECONDS [RATE [CHANNELS [PAUSE]]]]], 440 Hz for 2 s at
// 48000 Hz in stereo by default; with PAUSE (milliseconds), a pause that
// long after each quarter of a second written, so that the card runs out.
// tone -r ... writes the samples to standard output instead (raw, 16-bit
// little-endian), for a sound server: tone -r 440 2 | pacat. Says the rate the card took, what GETOSPACE says
// before and after, and the delay left when it is done writing; then
// SNDCTL_DSP_SYNC waits for the end.
#include <fcntl.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <linux/soundcard.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
    int raw = argc > 1 && strcmp(argv[1], "-r") == 0;
    if (raw) { argc--; argv++; }
    double hz = argc > 1 ? atof(argv[1]) : 440;
    double seconds = argc > 2 ? atof(argv[2]) : 2;
    int rate = argc > 3 ? atoi(argv[3]) : 48000;
    int channels = argc > 4 ? atoi(argv[4]) : 2;
    int pause_ms = argc > 5 ? atoi(argv[5]) : 0;
    int fd = raw ? 1 : open("/dev/dsp", O_WRONLY | O_CLOEXEC);
    if (fd < 0) { perror("/dev/dsp"); return 1; }
    int fmt = AFMT_S16_LE;
    audio_buf_info space;
    if (!raw && (ioctl(fd, SNDCTL_DSP_SETFMT, &fmt) < 0 || ioctl(fd, SNDCTL_DSP_CHANNELS, &channels) < 0 ||
        ioctl(fd, SNDCTL_DSP_SPEED, &rate) < 0)) {
        perror("ioctl");
        return 1;
    }
    if (!raw) ioctl(fd, SNDCTL_DSP_GETOSPACE, &space);
    if (!raw) printf("tone: %.0f Hz, %g s, at %d Hz, %d channels; room %d of %d fragments of %d bytes\n",
           hz, seconds, rate, channels, space.fragments, space.fragstotal, space.fragsize);
    long frames = (long)(seconds * rate);
    short buf[2048];
    long done = 0, next_pause = rate / 4;
    while (done < frames) {
        if (pause_ms > 0 && done >= next_pause) {
            struct timespec t = {pause_ms / 1000, (pause_ms % 1000) * 1000000L};
            nanosleep(&t, 0);
            next_pause += rate / 4;
        }
        int n = 0;
        while (n + channels <= 2048 && done < frames && (pause_ms == 0 || done < next_pause)) {
            short v = (short)(12000 * sin(2 * M_PI * hz * (double)done / rate));
            for (int c = 0; c < channels; c++) buf[n++] = v;
            done++;
        }
        const char *p = (const char *)buf;
        size_t left = n * sizeof(short);
        while (left > 0) {
            ssize_t w = write(fd, p, left);
            if (w < 0) { perror("write"); return 1; }
            p += w;
            left -= w;
        }
    }
    if (raw) return 0;
    int delay = 0;
    ioctl(fd, SNDCTL_DSP_GETODELAY, &delay);
    ioctl(fd, SNDCTL_DSP_GETOSPACE, &space);
    printf("tone: written; %d bytes still to play, room %d\n", delay, space.bytes);
    if (ioctl(fd, SNDCTL_DSP_SYNC, 0) < 0) { perror("SNDCTL_DSP_SYNC"); return 1; }
    printf("tone: played\n");
    close(fd);
    return 0;
}
