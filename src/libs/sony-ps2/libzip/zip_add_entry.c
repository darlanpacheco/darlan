

#include <stdlib.h>

#include "libzip/zipint.h"



zip_int64_t
_zip_add_entry(zip_t *za) {
    zip_uint64_t idx;

    if (za->nentry + 1 >= za->nentry_alloc) {
        zip_uint64_t additional_entries = 2 * za->nentry_alloc;

        if (additional_entries < 16) {
            additional_entries = 16;
        }
        else if (additional_entries > 1024) {
            additional_entries = 1024;
        }

        if (!ZIP_REALLOC(za->entry, za->nentry_alloc, additional_entries, &za->error)) {
            return -1;
        }
    }

    idx = za->nentry++;

    _zip_entry_init(za->entry + idx);

    return (zip_int64_t)idx;
}
