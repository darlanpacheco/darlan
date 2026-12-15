#ifndef TREES_H_
#define TREES_H_


#define DIST_CODE_LEN  512

#define MAX_BL_BITS 7

#define REP_3_6      16

#define REPZ_3_10    17

#define REPZ_11_138  18

static const int extra_lbits[LENGTH_CODES]
    = {0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0};

static const int extra_dbits[D_CODES]
    = {0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13};

static const int extra_blbits[BL_CODES]
    = {0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2,3,7};

static const unsigned char bl_order[BL_CODES]
    = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15};


void gen_codes        (ct_data *tree, int max_code, uint16_t *bl_count);

#endif
