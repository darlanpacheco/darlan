
#include "zbuild.h"
#include "zlib-ng/arch/generic/compare256_p.h"

#if OPTIMAL_CMP == 8
#  define COMPARE256          compare256_8
#elif defined(HAVE_BUILTIN_CTZLL)
#  define COMPARE256          compare256_64
#elif defined(HAVE_BUILTIN_CTZ)
#  define COMPARE256          compare256_32
#else
#  define COMPARE256          compare256_16
#endif

Z_INTERNAL uint32_t compare256_c(const uint8_t *src0, const uint8_t *src1) {
    return COMPARE256(src0, src1);
}

#define LONGEST_MATCH       longest_match_c
#include "match_tpl.h"

#define LONGEST_MATCH_SLOW
#define LONGEST_MATCH       longest_match_slow_c
#include "match_tpl.h"
