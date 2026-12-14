// Kernel mode setting on /dev/dri/card0, with the ioctls libdrm uses: the
// card's resources, the connector and its modes, two dumb buffers mapped
// and drawn into, framebuffers of them, the mode set, then page flips for a
// second, each waited for (poll) and its event read. Then the test card
// stays on the screen for the seconds given (default 0), and on exit the
// text screen comes back. One line each, "kms: ok ..." or "kms: FAIL ...".
#include <drm/drm.h>
#include <drm/drm_fourcc.h>
#include <drm/drm_mode.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

static int failed;

static void check(int ok, const char *what) {
    printf("kms: %s %s\n", ok ? "ok" : "FAIL", what);
    if (!ok) failed = 1;
}

static uint64_t now_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000 + (uint64_t)t.tv_nsec / 1000000;
}

// A test card: eight colour bars over a grey ramp, and a white frame.
static void draw(uint32_t *p, uint32_t pitch, uint32_t w, uint32_t h, int shade) {
    static const uint32_t bars[8] = { 0xFFFFFF, 0xFFFF00, 0x00FFFF, 0x00FF00, 0xFF00FF, 0xFF0000, 0x0000FF, 0x000000 };
    for (uint32_t y = 0; y < h; y++) {
        uint32_t *row = (uint32_t *)((char *)p + (size_t)y * pitch);
        for (uint32_t x = 0; x < w; x++) {
            uint32_t c;
            if (x < 4 || y < 4 || x >= w - 4 || y >= h - 4) c = 0xFFFFFF;
            else if (y < h * 2 / 3) c = bars[x * 8 / w];
            else { uint32_t g = x * 255 / w; c = g << 16 | g << 8 | g; }
            row[x] = shade ? c & 0x7F7F7F : c;
        }
    }
}

// The display's driver, as Linux names it: the PC's Bochs display, or a
// Raspberry Pi's framebuffer from its firmware.
#ifdef __aarch64__
#define DRIVER "simpledrm"
#else
#define DRIVER "bochs-drm"
#endif

int main(int argc, char **argv) {
    int hold = argc > 1 ? atoi(argv[1]) : 0;
    int fd = open("/dev/dri/card0", O_RDWR | O_CLOEXEC);
    check(fd >= 0, "open /dev/dri/card0");
    if (fd < 0) return 1;

    char name[32] = { 0 };
    struct drm_version v = { .name_len = sizeof name - 1, .name = name };
    check(ioctl(fd, DRM_IOCTL_VERSION, &v) == 0 && strcmp(name, DRIVER) == 0, "version: " DRIVER);
    struct drm_get_cap cap = { .capability = DRM_CAP_DUMB_BUFFER };
    check(ioctl(fd, DRM_IOCTL_GET_CAP, &cap) == 0 && cap.value == 1, "dumb buffers");
    struct drm_set_client_cap cc = { .capability = DRM_CLIENT_CAP_UNIVERSAL_PLANES, .value = 1 };
    check(ioctl(fd, DRM_IOCTL_SET_CLIENT_CAP, &cc) == 0, "universal planes");

    struct drm_mode_card_res res = { 0 };
    ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res);
    uint32_t crtcs[4], conns[4], encs[4];
    res.crtc_id_ptr = (uintptr_t)crtcs;
    res.connector_id_ptr = (uintptr_t)conns;
    res.encoder_id_ptr = (uintptr_t)encs;
    res.count_fbs = 0;
    check(res.count_crtcs == 1 && res.count_connectors == 1 && ioctl(fd, DRM_IOCTL_MODE_GETRESOURCES, &res) == 0,
          "resources: a CRTC, a connector");

    struct drm_mode_get_connector conn = { .connector_id = conns[0] };
    ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &conn);
    struct drm_mode_modeinfo modes[16];
    uint32_t props[8];
    uint64_t values[8];
    uint32_t encoders[4];
    conn.count_modes = conn.count_modes < 16 ? conn.count_modes : 16;
    conn.modes_ptr = (uintptr_t)modes;
    conn.props_ptr = (uintptr_t)props;
    conn.prop_values_ptr = (uintptr_t)values;
    conn.encoders_ptr = (uintptr_t)encoders;
    check(ioctl(fd, DRM_IOCTL_MODE_GETCONNECTOR, &conn) == 0 && conn.connection == 1 && conn.count_modes > 0,
          "connector: connected, with modes");
    struct drm_mode_modeinfo *mode = &modes[0];
    for (uint32_t i = 0; i < conn.count_modes; i++) {
        if (modes[i].type & DRM_MODE_TYPE_PREFERRED) mode = &modes[i];
    }
    printf("kms: mode %s, %u Hz\n", mode->name, mode->vrefresh);

    struct drm_mode_get_plane_res pr = { 0 };
    uint32_t planes[4];
    pr.plane_id_ptr = (uintptr_t)planes;
    pr.count_planes = 4;
    check(ioctl(fd, DRM_IOCTL_MODE_GETPLANERESOURCES, &pr) == 0 && pr.count_planes == 1, "a plane");
    struct drm_mode_obj_get_properties op = { .obj_id = planes[0], .obj_type = DRM_MODE_OBJECT_PLANE, .count_props = 8,
                                              .props_ptr = (uintptr_t)props, .prop_values_ptr = (uintptr_t)values };
    struct drm_mode_get_property gp = { 0 };
    int primary = 0;
    if (ioctl(fd, DRM_IOCTL_MODE_OBJ_GETPROPERTIES, &op) == 0) {
        for (uint32_t i = 0; i < op.count_props; i++) {
            gp.prop_id = props[i];
            if (ioctl(fd, DRM_IOCTL_MODE_GETPROPERTY, &gp) == 0 && strcmp(gp.name, "type") == 0)
                primary = values[i] == 1;                  // DRM_PLANE_TYPE_PRIMARY
        }
    }
    check(primary, "the plane: primary");

    uint32_t fbs[2];
    uint32_t *maps[2];
    struct drm_mode_create_dumb cd[2];
    for (int i = 0; i < 2; i++) {
        cd[i] = (struct drm_mode_create_dumb){ .width = mode->hdisplay, .height = mode->vdisplay, .bpp = 32 };
        check(ioctl(fd, DRM_IOCTL_MODE_CREATE_DUMB, &cd[i]) == 0, "create a dumb buffer");
        struct drm_mode_map_dumb md = { .handle = cd[i].handle };
        ioctl(fd, DRM_IOCTL_MODE_MAP_DUMB, &md);
        maps[i] = mmap(0, cd[i].size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, md.offset);
        check(maps[i] != MAP_FAILED, "map it");
        draw(maps[i], cd[i].pitch, mode->hdisplay, mode->vdisplay, i);
        struct drm_mode_fb_cmd2 f = { .width = mode->hdisplay, .height = mode->vdisplay, .pixel_format = DRM_FORMAT_XRGB8888 };
        f.handles[0] = cd[i].handle;
        f.pitches[0] = cd[i].pitch;
        check(ioctl(fd, DRM_IOCTL_MODE_ADDFB2, &f) == 0, "a framebuffer of it");
        fbs[i] = f.fb_id;
    }

    struct drm_mode_crtc crtc = { .crtc_id = crtcs[0], .fb_id = fbs[0], .mode_valid = 1, .mode = *mode,
                                  .set_connectors_ptr = (uintptr_t)conns, .count_connectors = 1 };
    check(ioctl(fd, DRM_IOCTL_MODE_SETCRTC, &crtc) == 0, "set the mode");

    int flips = 0;
    uint64_t start = now_ms();
    while (now_ms() - start < 1000) {
        struct drm_mode_crtc_page_flip pf = { .crtc_id = crtcs[0], .fb_id = fbs[(flips + 1) % 2],
                                              .flags = DRM_MODE_PAGE_FLIP_EVENT, .user_data = 1000 + flips };
        if (ioctl(fd, DRM_IOCTL_MODE_PAGE_FLIP, &pf) != 0) break;
        struct pollfd p = { .fd = fd, .events = POLLIN };
        if (poll(&p, 1, 1000) != 1) break;
        struct drm_event_vblank ev;
        if (read(fd, &ev, sizeof ev) != sizeof ev || ev.base.type != DRM_EVENT_FLIP_COMPLETE || ev.user_data != (uint64_t)(1000 + flips)) break;
        flips++;
    }
    printf("kms: %d flips in a second\n", flips);
    check(flips >= 50 && flips <= 61, "page flips at 60 a second, each with its event");
    if (flips % 2) {                                    // the first buffer shows, as the screenshot expects
        struct drm_mode_crtc_page_flip pf = { .crtc_id = crtcs[0], .fb_id = fbs[0] };
        ioctl(fd, DRM_IOCTL_MODE_PAGE_FLIP, &pf);
    }
    printf("kms: %s\n", failed ? "some FAILED" : "all ok");
    fflush(stdout);
    if (hold) sleep(hold);
    return failed;
}
