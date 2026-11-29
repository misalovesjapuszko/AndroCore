// Freestanding AArch64 guest: EventHub discovery followed by host touch input.
// No Android ROM or target libc is needed.
typedef unsigned short u16;
typedef unsigned int u32;
struct event { long seconds, micros; u16 type, code; int value; };
struct input_id { u16 bus, vendor, product, version; };
struct absinfo { int value, min, max, fuzz, flat, resolution; };
struct pollfd { int fd; short events, revents; };
struct timespec { long seconds, nanos; };

static long sc(long nr, long a, long b, long c, long d) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = 0;
    register long x5 __asm__("x5") = 0;
    register long x8 __asm__("x8") = nr;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x8) : "memory", "cc");
    return x0;
}
static void say(const char *s) {
    long len = 0;
    while (s[len]) ++len;
    sc(64, 1, (long)s, len, 0);
}
__attribute__((noreturn)) static void finish(int status) {
    sc(94, status, 0, 0, 0);
    for (;;) {}
}
static void check(int ok, const char *message) {
    if (!ok) { say("FAIL: "); say(message); say("\n"); finish(1); }
}
static int equal(const char *a, const char *b) {
    while (*a && *a == *b) { ++a; ++b; }
    return *a == *b;
}
static long open_device(const char *name) { return sc(56, -100, (long)name, 2 | 0x800, 0); }
static long query(int fd, u32 request, void *out) { return sc(29, fd, request, (long)out, 0); }
static void expect_file(const char *path, const char *expected) {
    long fd = sc(56, -100, (long)path, 0, 0);
    check(fd >= 0, path);
    char value[64] = {0};
    long size = sc(63, fd, (long)value, sizeof(value)-1, 0);
    check(size > 0 && equal(value, expected), path);
    sc(57, fd, 0, 0, 0);
}

__attribute__((noreturn)) void _start(void) {
    long dir = sc(56, -100, (long)"/dev/input", 0x10000, 0);
    check(dir >= 0, "EventHub cannot open /dev/input");
    char entries[1024];
    long length = sc(61, dir, (long)entries, sizeof(entries), 0);
    check(length > 0, "EventHub cannot enumerate /dev/input");
    int found0 = 0, found1 = 0;
    for (long i = 0; i < length;) {
        u16 reclen = *(u16 *)(entries + i + 16);
        check(reclen >= 24 && i + reclen <= length, "valid directory record");
        if (equal(entries + i + 19, "event0")) found0 = entries[i+18] == 2;
        if (equal(entries + i + 19, "event1")) found1 = entries[i+18] == 2;
        i += reclen;
    }
    check(found0 && found1, "both evdev character devices are listed");
    long watch = sc(26, 0x800, 0, 0, 0);
    check(watch >= 0 && sc(27, watch, (long)"/dev/input", 0x100, 0) >= 0,
          "init and EventHub can watch /dev/input");
    say("INPUT_DIRECTORY_OK\n");
    long touch = open_device("/dev/input/event0");
    long keys = open_device("/dev/input/event1");
    check(touch >= 0 && keys >= 0, "open registered input devices");
    int version = 0;
    struct input_id id = {0};
    check(query(touch, 0x80044501, &version) == 0 && version == 0x010001,
          "EVIOCGVERSION must return zero as required by Android EventHub");
    check(query(touch, 0x80084502, &id) == 0 && id.vendor == 0x18d1 && id.product == 0x4ee1,
          "EVIOCGID must return zero and touchscreen identity");
    check(query(keys, 0x80084502, &id) == 0 && id.product == 0x4ee2, "separate key identity");
    char name[64] = {0};
    check(query(touch, 0x80404506, name) > 0 && equal(name, "indroid-touchscreen"),
          "variable-length EVIOCGNAME returns bytes copied");
    struct absinfo axis = {0};
    check(query(touch, 0x80184575, &axis) == 0 && axis.max == 1079, "EVIOCGABS X returns zero and width");
    check(query(touch, 0x80184576, &axis) == 0 && axis.max == 2339, "EVIOCGABS Y returns zero and height");
    check(query(touch, 0x80044501, (void *)0) == -14, "fixed query preserves EFAULT");
    unsigned char props[8] = {0};
    check(query(touch, 0x80084509, props) >= 0 && (props[0] & 2), "direct touchscreen property");
    unsigned char absbits[8] = {0};
    check(query(touch, 0x80084523, absbits) >= 0 && (absbits[0x35/8] & (1 << (0x35%8))), "multitouch X capability");
    say("INPUT_DISCOVERY_OK\n");
    long second = open_device("/dev/input/event0");
    check(second >= 0, "second independent reader");
    struct event events[64], copy[64];
    check(sc(63, touch, (long)events, sizeof(events), 0) == -11, "empty input is nonblocking");
    // The Rust console callback sends down, move and lift after this write.
    say("INPUT_READY\n");
    struct pollfd poll = {(int)touch, 1, 0};
    struct timespec timeout = {1, 0};
    check(sc(73, (long)&poll, 1, (long)&timeout, 0) == 1 && (poll.revents & 1), "host input makes evdev poll readable");
    long bytes = sc(63, touch, (long)events, sizeof(events), 0);
    check(bytes > 0 && bytes % sizeof(struct event) == 0, "whole input_event records");
    check(sc(63, second, (long)copy, sizeof(copy), 0) == bytes, "every reader receives host events");
    for (long i = 0; i < bytes; ++i) check(((char *)events)[i] == ((char *)copy)[i], "same event stream per reader");
    int reports = 0, down = 0, up = 0, startx = 0, endx = 0, starty = 0, endy = 0, tracking = 0, lift = 0;
    for (long i = 0; i < bytes / (long)sizeof(struct event); ++i) {
        struct event *e = &events[i];
        if (e->type == 0 && e->code == 0) ++reports;
        if (e->type == 1 && e->code == 0x14a) { down |= e->value == 1; up |= e->value == 0; }
        if (e->type == 3 && e->code == 0x35) { startx |= e->value == 100; endx |= e->value == 300; }
        if (e->type == 3 && e->code == 0x36) { starty |= e->value == 200; endy |= e->value == 400; }
        if (e->type == 3 && e->code == 0x39) { tracking |= e->value == 42; lift |= e->value == -1; }
    }
    check(reports == 3 && down && up && startx && endx && starty && endy && tracking && lift, "complete host down/move/up sequence");
    check(sc(63, touch, (long)events, sizeof(events), 0) == -11, "read drains the event queue");
    say("INPUT_TOUCH_OK\n");
    expect_file("/sys/class/power_supply/battery/capacity", "62\n");
    expect_file("/sys/class/power_supply/battery/status", "Discharging\n");
    expect_file("/sys/class/power_supply/ac/online", "0\n");
    say("HOST_CONTROLS_READY\n");
    expect_file("/sys/class/power_supply/battery/capacity", "63\n");
    expect_file("/sys/class/power_supply/battery/status", "Charging\n");
    expect_file("/sys/class/power_supply/ac/online", "1\n");
    bytes = sc(63, keys, (long)events, sizeof(events), 0);
    check(bytes == 24 * (long)sizeof(struct event), "six host key presses and releases with SYN_REPORT");
    const int codes[6] = {114, 115, 116, 158, 172, 580};
    for (int i = 0; i < 6; ++i) {
        check(events[i*4].type == 1 && events[i*4].code == codes[i] && events[i*4].value == 1, "host key down");
        check(events[i*4+2].type == 1 && events[i*4+2].code == codes[i] && events[i*4+2].value == 0, "host key up");
    }
    say("HOST_BATTERY_AND_KEYS_OK\n");
    finish(0);
}
