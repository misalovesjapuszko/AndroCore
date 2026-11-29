#include <stdint.h>
#include <stdio.h>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <string.h>

struct version { int major, minor, patch; uint64_t name_len; char *name; uint64_t date_len; char *date; uint64_t desc_len; char *desc; };
struct getcap { uint64_t cap, value; };
struct getparam { uint64_t param; uint64_t value; };
struct getcaps { uint32_t id, version; uint64_t addr; uint32_t size, pad; };
struct queue_work { uint64_t sync, thread; int32_t fd; uint32_t pad; };
struct fence_info { char object[32], driver[32]; int32_t status; uint32_t flags; uint64_t timestamp; };
struct file_info { char name[32]; int32_t status; uint32_t flags, count, pad; uint64_t fences; };
static int sync_file_info(void) {
    int sync = open("/dev/goldfish_sync", O_RDWR);
    if (sync < 0) return 10;
    struct queue_work work = {.fd = -1};
    if (ioctl(sync, 0xc0184000, &work) || work.fd < 0) return 11;
    struct file_info info = {0};
    // SurfaceFlinger first queries the count, then the actual fence data.
    if (ioctl(work.fd, 0xc0383e04, &info) || info.count != 1 || info.status != 1 || strcmp(info.name, "indroid-gpu")) return 12;
    struct fence_info fence = {0};
    info.count = 1; info.fences = (uintptr_t)&fence;
    if (ioctl(work.fd, 0xc0383e04, &info) || fence.status != 1 || !fence.timestamp || strcmp(fence.object, "virtio_gpu") || strcmp(fence.driver, "virtio_gpu")) return 13;
    close(work.fd); close(sync);
    puts("SYNC_FILE_INFO_OK");
    return 0;
}
int main(void) {
    int sync = sync_file_info();
    if (sync) return sync;
    int fd = open("/dev/dri/renderD128", O_RDWR);
    if (fd < 0) { perror("open"); return 1; }
    char name[32] = {0}, caps[8] = {0};
    struct version v = {.name_len = sizeof(name), .name = name};
    uint64_t value = 123;
    struct getparam p = {1, (uint64_t)&value};
    struct getcap drmcap = {5, 123};
    struct getcaps c = {3, 0, (uint64_t)caps, sizeof(caps), 0};
    if (ioctl(fd, 0xc0406400, &v) || ioctl(fd, 0xc010640c, &drmcap) || ioctl(fd, 0xc0106443, &p) || ioctl(fd, 0xc0186449, &c)) { perror("ioctl"); return 1; }
    printf("driver=%s prime=%llu param=%llu caps=%s\n", name, (unsigned long long)drmcap.value, (unsigned long long)value, caps);
    close(fd);
    return 0;
}
