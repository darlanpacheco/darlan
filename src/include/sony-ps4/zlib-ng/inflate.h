

#ifndef INFLATE_H_
#define INFLATE_H_

#include "crc32.h"

#ifdef S390_DFLTCC_INFLATE
#  include "arch/s390/dfltcc_common.h"
#  define HAVE_ARCH_INFLATE_STATE
#endif

#ifndef NO_GZIP
#  define GUNZIP
#endif

typedef enum {
    HEAD = 16180,
    FLAGS,
    TIME,
    OS,
    EXLEN,
    EXTRA,
    NAME,
    COMMENT,
    HCRC,
    DICTID,
    DICT,
        TYPE,
        TYPEDO,
        STORED,
        COPY_,
        COPY,
        TABLE,
        LENLENS,
        CODELENS,
            LEN_,
            LEN,
            LENEXT,
            DIST,
            DISTEXT,
            MATCH,
            LIT,
    CHECK,
    LENGTH,
    DONE,
    BAD,
    SYNC
} inflate_mode;

typedef struct inflate_state inflate_state;

typedef struct inflate_allocs_s {
    char            *buf_start;
    free_func        zfree;
    inflate_state   *state;
    unsigned char   *window;
} inflate_allocs;

struct ALIGNED_(64) inflate_state {
    PREFIX3(stream) *strm;
    inflate_mode mode;
    int last;
    int wrap;
    int havedict;
    int flags;
    unsigned was;
    unsigned long check;
    unsigned long total;
    PREFIX(gz_headerp) head;
    int back;

    unsigned wbits;
    uint32_t wsize;
    uint32_t wbufsize;
    uint32_t whave;
    uint32_t wnext;
    unsigned char *window;
    uint32_t chunksize;

    uint64_t hold;
    unsigned bits;
    unsigned lenbits;
    code const *lencode;
    code const *distcode;
    unsigned distbits;
    uint32_t length;
    unsigned offset;
    unsigned extra;
    unsigned ncode;
    unsigned nlen;
    unsigned ndist;
    uint32_t have;
    code *next;

#if defined(_M_IX86) || defined(_M_ARM)
    uint32_t padding[1];
#endif
    struct crc32_fold_s ALIGNED_(16) crc_fold;

    uint16_t lens[320];
    uint16_t work[288];
    code codes[ENOUGH];

    inflate_allocs *alloc_bufs;

#ifdef INFLATE_STRICT
    unsigned dmax;
#endif
#ifdef INFLATE_ALLOW_INVALID_DISTANCE_TOOFAR_ARRR
    int sane;
#endif
#ifdef HAVE_ARCH_INFLATE_STATE
    arch_inflate_state arch;
#endif
#if defined(_M_IX86) || defined(_M_ARM)
    int padding2[8];
#endif
};

void Z_INTERNAL PREFIX(fixedtables)(struct inflate_state *state);
Z_INTERNAL inflate_allocs* alloc_inflate(PREFIX3(stream) *strm);
Z_INTERNAL void free_inflate(PREFIX3(stream) *strm);

#endif
