// SPDX-License-Identifier: MPL-2.0

#include "FZTunnelSupport.h"

#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>

// Darwin's utun control socket ABI. The iOS SDK omits the corresponding
// kernel control headers. Keep these declarations local to this file.
struct fz_ctl_info {
    uint32_t ctl_id;
    char ctl_name[96];
};

struct fz_sockaddr_ctl {
    uint8_t sc_len;
    uint8_t sc_family;
    uint16_t ss_sysaddr;
    uint32_t sc_id;
    uint32_t sc_unit;
    uint32_t sc_reserved[5];
};

#define FZ_CTLIOCGINFO _IOWR('N', 3, struct fz_ctl_info)
#define FZ_AF_SYSTEM 32
#define FZ_SYSPROTO_CONTROL 2
#define FZ_UTUN_OPT_IFNAME 2

int32_t fz_find_utun_fd(void) {
    struct fz_ctl_info info;
    memset(&info, 0, sizeof(info));
    strlcpy(info.ctl_name, "com.apple.net.utun_control", sizeof(info.ctl_name));
    for (int32_t fd = 0; fd <= 1024; fd++) {
        struct fz_sockaddr_ctl address;
        socklen_t length = sizeof(address);
        memset(&address, 0, sizeof(address));
        if (getpeername(fd, (struct sockaddr *)&address, &length) != 0 ||
            length < sizeof(address) || address.sc_family != FZ_AF_SYSTEM) {
            continue;
        }
        if (info.ctl_id == 0 && ioctl(fd, FZ_CTLIOCGINFO, &info) != 0) {
            continue;
        }
        if (address.sc_id == info.ctl_id) {
            return fd;
        }
    }
    return -1;
}

int32_t fz_utun_name(int32_t fd, char *name, uint32_t capacity) {
    if (fd < 0 || name == NULL || capacity < 16) {
        return -1;
    }
    socklen_t length = (socklen_t)capacity;
    if (getsockopt(fd, FZ_SYSPROTO_CONTROL, FZ_UTUN_OPT_IFNAME, name, &length) != 0) {
        return -1;
    }
    name[capacity - 1] = '\0';
    return 0;
}
