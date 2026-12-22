

#include "libzip/zipint.h"


zip_error_t *
zip_source_error(zip_source_t *src) {
    return &src->error;
}

bool
_zip_source_had_error(zip_source_t *src) {
    return zip_source_error(src)->zip_err != ZIP_ER_OK;
}
