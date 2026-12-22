
#ifndef ZUTIL_P_H
#define ZUTIL_P_H

#if defined(HAVE_POSIX_MEMALIGN) || defined(HAVE_ALIGNED_ALLOC)
#  include <stdlib.h>
#elif defined(__FreeBSD__)
#  include <stdlib.h>
#  include <malloc_np.h>
#elif defined(HAVE_MEMALIGN) || defined(HAVE__ALIGNED_MALLOC)
#  include <malloc.h>
#else
#  include <stdlib.h>
#endif

static inline void *zng_alloc(size_t size) {
#ifdef HAVE_ALIGNED_ALLOC
    size = (size + (64 - 1)) & ~(64 - 1);
    return (void *)aligned_alloc(64, size);
#elif defined(HAVE_POSIX_MEMALIGN)
    void *ptr;
    return posix_memalign(&ptr, 64, size) ? NULL : ptr;
#elif defined(HAVE__ALIGNED_MALLOC)
    return (void *)_aligned_malloc(size, 64);
#elif defined(HAVE_MEMALIGN)
    return (void *)memalign(64, size);
#else
    return (void *)malloc(size);
#endif
}

static inline void zng_free(void *ptr) {
#if defined(HAVE__ALIGNED_MALLOC) && !defined(HAVE_POSIX_MEMALIGN) && !defined(HAVE_ALIGNED_ALLOC)
    _aligned_free(ptr);
#else
    free(ptr);
#endif
}

#endif
