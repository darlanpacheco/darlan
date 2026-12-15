#ifndef INFTREES_H_
#define INFTREES_H_



typedef struct {
    unsigned char op;
    unsigned char bits;
    uint16_t val;
} code;


#define ENOUGH_LENS 1332
#define ENOUGH_DISTS 592
#define ENOUGH (ENOUGH_LENS+ENOUGH_DISTS)

typedef enum {
    CODES,
    LENS,
    DISTS
} codetype;

int Z_INTERNAL zng_inflate_table (codetype type, uint16_t *lens, unsigned codes,
                                  code * *table, unsigned *bits, uint16_t *work);

#endif
