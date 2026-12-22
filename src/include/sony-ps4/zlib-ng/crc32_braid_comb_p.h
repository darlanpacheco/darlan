#ifndef CRC32_BRAID_COMB_P_H_
#define CRC32_BRAID_COMB_P_H_

static uint32_t multmodp(uint32_t a, uint32_t b) {
    uint32_t m, p;

    m = (uint32_t)1 << 31;
    p = 0;
    for (;;) {
        if (a & m) {
            p ^= b;
            if ((a & (m - 1)) == 0)
                break;
        }
        m >>= 1;
        b = b & 1 ? (b >> 1) ^ POLY : b >> 1;
    }
    return p;
}

static uint32_t x2nmodp(z_off64_t n, unsigned k) {
    uint32_t p;

    p = (uint32_t)1 << 31;
    while (n) {
        if (n & 1)
            p = multmodp(x2n_table[k & 31], p);
        n >>= 1;
        k++;
    }
    return p;
}

#endif
