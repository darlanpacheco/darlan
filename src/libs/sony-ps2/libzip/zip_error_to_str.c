

#include <stdio.h>
#include <string.h>

#define _ZIP_COMPILING_DEPRECATED
#include "libzip/zipint.h"


ZIP_EXTERN int
zip_error_to_str(char *buf, zip_uint64_t len, int ze, int se) {
    zip_error_t error;
    const char *error_string;
    int ret;

    zip_error_init(&error);
    zip_error_set(&error, ze, se);

    error_string = zip_error_strerror(&error);

    ret = snprintf_s(buf, ZIP_MIN(len, SIZE_MAX), error_string, strlen(error_string));

    zip_error_fini(&error);

    return ret;
}
