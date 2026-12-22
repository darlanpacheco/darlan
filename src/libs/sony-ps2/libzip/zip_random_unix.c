
#include "libzip/zipint.h"

#ifdef HAVE_CRYPTO
#include "libzip/zip_crypto.h"
#endif

#ifdef HAVE_ARC4RANDOM

#include <stdlib.h>

#ifndef HAVE_SECURE_RANDOM
ZIP_EXTERN bool
zip_secure_random(zip_uint8_t *buffer, zip_uint16_t length) {
    arc4random_buf(buffer, length);
    return true;
}
#endif

#ifndef HAVE_RANDOM_UINT32
zip_uint32_t
zip_random_uint32(void) {
    return arc4random();
}
#endif

#else

#ifndef HAVE_SECURE_RANDOM
#include <fcntl.h>
#include <unistd.h>

ZIP_EXTERN bool
zip_secure_random(zip_uint8_t *buffer, zip_uint16_t length) {
    int fd;

    if ((fd = open("/dev/urandom", O_RDONLY)) < 0) {
        return false;
    }

    if (read(fd, buffer, length) != length) {
        close(fd);
        return false;
    }

    close(fd);
    return true;
}
#endif

#ifndef HAVE_RANDOM_UINT32
#include <stdlib.h>

#ifndef HAVE_RANDOM
#define srandom srand
#define random rand
#endif

zip_uint32_t
zip_random_uint32(void) {
    static bool seeded = false;

    zip_uint32_t value;

    if (zip_secure_random((zip_uint8_t *)&value, sizeof(value))) {
        return value;
    }

    if (!seeded) {
        srandom((unsigned int)time(NULL));
        seeded = true;
    }

    return (zip_uint32_t)random();
}
#endif

#endif
