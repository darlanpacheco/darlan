
#include "common.h"

#ifdef PS_DEC

#include "bits.h"
#include "ps_dec.h"

typedef const int8_t (*ps_huff_tab)[2];

static const uint8_t nr_iid_par_tab[] = {
    10, 20, 34, 10, 20, 34, 0, 0
};
static const uint8_t nr_ipdopd_par_tab[] = {
    5, 11, 17, 5, 11, 17, 0, 0
};
static const uint8_t nr_icc_par_tab[] = {
    10, 20, 34, 10, 20, 34, 0, 0
};
static const uint8_t num_env_tab[][4] = {
    { 0, 1, 2, 4 },
    { 1, 2, 3, 4 }
};

static const int8_t f_huff_iid_def[][2] = {
    { -31, 1 },
    { 2, 3 },
    { -30, -32 },
    { 4, 5 },
    { -29, -33 },
    { 6, 7 },
    { -28, -34 },
    { 8, 9 },
    { -35, -27 },
    { -26, 10 },
    { -36, 11 },
    { -25, 12 },
    { -37, 13 },
    { -38, 14 },
    { -24, 15 },
    { 16, 17 },
    { -23, -39 },
    { 18, 19 },
    { -22, -21 },
    { 20, 21 },
    { -40, -20 },
    { 22, 23 },
    { -41, 24 },
    { 25, 26 },
    { -42, -45 },
    { -44, -43 },
    { -19, 27 },
    { -18, -17 }
};

static const int8_t t_huff_iid_def[][2] = {
    { -31, 1 },
    { -32, 2 },
    { -30, 3 },
    { -33, 4 },
    { -29, 5 },
    { -34, 6 },
    { -28, 7 },
    { -35, 8 },
    { -27, 9 },
    { -36, 10 },
    { -26, 11 },
    { -37, 12 },
    { -25, 13 },
    { -24, 14 },
    { -38, 15 },
    { 16, 17 },
    { -23, -39 },
    { 18, 19 },
    { 20, 21 },
    { 22, 23 },
    { -22, -45 },
    { -44, -43 },
    { 24, 25 },
    { 26, 27 },
    { -42, -41 },
    { -40, -21 },
    { -20, -19 },
    { -18, -17 }
};

static const int8_t f_huff_iid_fine[][2] = {
    { 1, -31 },
    { 2, 3 },
    { 4, -32 },
    { -30, 5 },
    { -33, -29 },
    { 6, 7 },
    { -34, -28 },
    { 8, 9 },
    { -35, -27 },
    { 10, 11 },
    { -36, -26 },
    { 12, 13 },
    { -37, -25 },
    { 14, 15 },
    { -24, 16 },
    { 17, 18 },
    { 19, -39 },
    { -23, 20 },
    { 21, -38 },
    { -21, 22 },
    { 23, -40 },
    { -22, 24 },
    { -42, -20 },
    { 25, 26 },
    { 27, -41 },
    { 28, -43 },
    { -19, 29 },
    { 30, 31 },
    { 32, -45 },
    { -17, 33 },
    { 34, -44 },
    { -18, 35 },
    { 36, 37 },
    { 38, -46 },
    { -16, 39 },
    { 40, 41 },
    { 42, 43 },
    { -48, -14 },
    { 44, 45 },
    { 46, 47 },
    { 48, 49 },
    { -47, -15 },
    { -52, -10 },
    { -50, -12 },
    { -49, -13 },
    { 50, 51 },
    { 52, 53 },
    { 54, 55 },
    { 56, 57 },
    { 58, 59 },
    { -57, -56 },
    { -59, -58 },
    { -53, -9 },
    { -55, -54 },
    { -6, -5 },
    { -8, -7 },
    { -2, -1 },
    { -4, -3 },
    { -61, -60 },
    { -51, -11 }
};

static const int8_t t_huff_iid_fine[][2] = {
    { 1, -31 },
    { -30, 2 },
    { 3, -32 },
    { 4, 5 },
    { 6, 7 },
    { -33, -29 },
    { 8, -34 },
    { -28, 9 },
    { -35, -27 },
    { 10, 11 },
    { -26, 12 },
    { 13, 14 },
    { -37, -25 },
    { 15, 16 },
    { 17, -36 },
    { 18, -38 },
    { -24, 19 },
    { 20, 21 },
    { -22, 22 },
    { 23, 24 },
    { -39, -23 },
    { 25, 26 },
    { -20, 27 },
    { 28, 29 },
    { -41, -21 },
    { 30, 31 },
    { 32, -40 },
    { 33, -44 },
    { -18, 34 },
    { 35, 36 },
    { 37, -43 },
    { -19, 38 },
    { 39, -42 },
    { 40, 41 },
    { 42, 43 },
    { 44, 45 },
    { 46, -46 },
    { -16, 47 },
    { -45, -17 },
    { 48, 49 },
    { -52, -51 },
    { -13, -12 },
    { -50, -49 },
    { 50, 51 },
    { 52, 53 },
    { 54, 55 },
    { 56, -48 },
    { -14, 57 },
    { 58, -47 },
    { -15, 59 },
    { -57, -5 },
    { -59, -58 },
    { -2, -1 },
    { -4, -3 },
    { -61, -60 },
    { -56, -6 },
    { -55, -7 },
    { -54, -8 },
    { -53, -9 },
    { -11, -10 }
};

static const int8_t f_huff_icc[][2] = {
    { -31, 1 },
    { -30, 2 },
    { -32, 3 },
    { -29, 4 },
    { -33, 5 },
    { -28, 6 },
    { -34, 7 },
    { -27, 8 },
    { -26, 9 },
    { -35, 10 },
    { -25, 11 },
    { -36, 12 },
    { -24, 13 },
    { -37, -38 }
};

static const int8_t t_huff_icc[][2] = {
    { -31, 1 },
    { -30, 2 },
    { -32, 3 },
    { -29, 4 },
    { -33, 5 },
    { -28, 6 },
    { -34, 7 },
    { -27, 8 },
    { -35, 9 },
    { -26, 10 },
    { -36, 11 },
    { -25, 12 },
    { -37, 13 },
    { -38, -24 }
};

static const int8_t f_huff_ipd[][2] = {
    { 1, -31 },
    { 2, 3 },
    { -30, 4 },
    { 5, 6 },
    { -27, -26 },
    { -28, -25 },
    { -29, -24 }
};

static const int8_t t_huff_ipd[][2] = {
    { 1, -31 },
    { 2, 3 },
    { 4, 5 },
    { -30, -24 },
    { -26, 6 },
    { -29, -25 },
    { -27, -28 }
};

static const int8_t f_huff_opd[][2] = {
    { 1, -31 },
    { 2, 3 },
    { -24, -30 },
    { 4, 5 },
    { -28, -25 },
    { -29, 6 },
    { -26, -27 }
};

static const int8_t t_huff_opd[][2] = {
    { 1, -31 },
    { 2, 3 },
    { 4, 5 },
    { -30, -24 },
    { -26, -29 },
    { -25, 6 },
    { -27, -28 }
};

static uint16_t ps_extension(ps_info *ps, bitfile *ld,
                             const uint8_t ps_extension_id,
                             const uint16_t num_bits_left);
static void huff_data(bitfile *ld, const uint8_t dt, const uint8_t nr_par,
                      ps_huff_tab t_huff, ps_huff_tab f_huff, int8_t *par);
static INLINE int8_t ps_huff_dec(bitfile *ld, ps_huff_tab t_huff);


uint16_t ps_data(ps_info *ps, bitfile *ld, uint8_t *header)
{
    uint8_t tmp, n;
    uint16_t bits = (uint16_t)faad_get_processed_bits(ld);

    *header = 0;

    if (faad_get1bit(ld
        DEBUGVAR(1,1000,"ps_data(): enable_ps_header")))
    {
        *header = 1;

        ps->header_read = 1;

        ps->use34hybrid_bands = 0;

        ps->enable_iid = (uint8_t)faad_get1bit(ld
            DEBUGVAR(1,1001,"ps_data(): enable_iid"));

        if (ps->enable_iid)
        {
            ps->iid_mode = (uint8_t)faad_getbits(ld, 3
                DEBUGVAR(1,1002,"ps_data(): iid_mode"));

            ps->nr_iid_par = nr_iid_par_tab[ps->iid_mode];
            ps->nr_ipdopd_par = nr_ipdopd_par_tab[ps->iid_mode];

            if (ps->iid_mode == 2 || ps->iid_mode == 5)
                ps->use34hybrid_bands = 1;

            ps->ipd_mode = ps->iid_mode;
        }

        ps->enable_icc = (uint8_t)faad_get1bit(ld
            DEBUGVAR(1,1003,"ps_data(): enable_icc"));

        if (ps->enable_icc)
        {
            ps->icc_mode = (uint8_t)faad_getbits(ld, 3
                DEBUGVAR(1,1004,"ps_data(): icc_mode"));

            ps->nr_icc_par = nr_icc_par_tab[ps->icc_mode];

            if (ps->icc_mode == 2 || ps->icc_mode == 5)
                ps->use34hybrid_bands = 1;
        }

        ps->enable_ext = (uint8_t)faad_get1bit(ld
            DEBUGVAR(1,1005,"ps_data(): enable_ext"));
    }

    if (ps->header_read == 0)
    {
        ps->ps_data_available = 0;
        return 1;
    }

    ps->frame_class = (uint8_t)faad_get1bit(ld
        DEBUGVAR(1,1006,"ps_data(): frame_class"));
    tmp = (uint8_t)faad_getbits(ld, 2
        DEBUGVAR(1,1007,"ps_data(): num_env_idx"));

    ps->num_env = num_env_tab[ps->frame_class][tmp];

    if (ps->frame_class)
    {
        for (n = 1; n < ps->num_env+1; n++)
        {
            ps->border_position[n] = (uint8_t)faad_getbits(ld, 5
                DEBUGVAR(1,1008,"ps_data(): border_position")) + 1;
        }
    }

    if (ps->enable_iid)
    {
        for (n = 0; n < ps->num_env; n++)
        {
            ps->iid_dt[n] = (uint8_t)faad_get1bit(ld
                DEBUGVAR(1,1009,"ps_data(): iid_dt"));

            if (ps->iid_mode < 3)
            {
                huff_data(ld, ps->iid_dt[n], ps->nr_iid_par, t_huff_iid_def,
                    f_huff_iid_def, ps->iid_index[n]);
            } else {
                huff_data(ld, ps->iid_dt[n], ps->nr_iid_par, t_huff_iid_fine,
                    f_huff_iid_fine, ps->iid_index[n]);
            }
        }
    }

    if (ps->enable_icc)
    {
        for (n = 0; n < ps->num_env; n++)
        {
            ps->icc_dt[n] = (uint8_t)faad_get1bit(ld
                DEBUGVAR(1,1010,"ps_data(): icc_dt"));

            huff_data(ld, ps->icc_dt[n], ps->nr_icc_par, t_huff_icc,
                f_huff_icc, ps->icc_index[n]);
        }
    }

    if (ps->enable_ext)
    {
        uint16_t num_bits_left;
        uint16_t cnt = (uint16_t)faad_getbits(ld, 4
            DEBUGVAR(1,1011,"ps_data(): ps_extension_size"));
        if (cnt == 15)
        {
            cnt += (uint16_t)faad_getbits(ld, 8
                DEBUGVAR(1,1012,"ps_data(): esc_count"));
        }

        num_bits_left = 8 * cnt;
        while (num_bits_left > 7)
        {
            uint16_t bits_read;
            uint8_t ps_extension_id = (uint8_t)faad_getbits(ld, 2
                DEBUGVAR(1,1013,"ps_data(): ps_extension_size"));

            num_bits_left -= 2;
            bits_read = ps_extension(ps, ld, ps_extension_id, num_bits_left);

            if (bits_read > num_bits_left)
                num_bits_left = 0;
            else
                num_bits_left -= bits_read;
        }

        faad_getbits(ld, num_bits_left
            DEBUGVAR(1,1014,"ps_data(): fill_bits"));
    }

    bits = (uint16_t)faad_get_processed_bits(ld) - bits;

    ps->ps_data_available = 1;

    return bits;
}

static uint16_t ps_extension(ps_info *ps, bitfile *ld,
                             const uint8_t ps_extension_id,
                             const uint16_t num_bits_left)
{
    uint8_t n;
    uint16_t bits = (uint16_t)faad_get_processed_bits(ld);
    (void)num_bits_left;

    if (ps_extension_id == 0)
    {
        ps->enable_ipdopd = (uint8_t)faad_get1bit(ld
            DEBUGVAR(1,1015,"ps_extension(): enable_ipdopd"));

        if (ps->enable_ipdopd)
        {
            for (n = 0; n < ps->num_env; n++)
            {
                ps->ipd_dt[n] = (uint8_t)faad_get1bit(ld
                    DEBUGVAR(1,1016,"ps_extension(): ipd_dt"));

                huff_data(ld, ps->ipd_dt[n], ps->nr_ipdopd_par, t_huff_ipd,
                    f_huff_ipd, ps->ipd_index[n]);

                ps->opd_dt[n] = (uint8_t)faad_get1bit(ld
                    DEBUGVAR(1,1017,"ps_extension(): opd_dt"));

                huff_data(ld, ps->opd_dt[n], ps->nr_ipdopd_par, t_huff_opd,
                    f_huff_opd, ps->opd_index[n]);
            }
        }
        faad_get1bit(ld
            DEBUGVAR(1,1018,"ps_extension(): reserved_ps"));
    }

    bits = (uint16_t)faad_get_processed_bits(ld) - bits;

    return bits;
}

static void huff_data(bitfile *ld, const uint8_t dt, const uint8_t nr_par,
                      ps_huff_tab t_huff, ps_huff_tab f_huff, int8_t *par)
{
    uint8_t n;

    if (dt)
    {
        for (n = 0; n < nr_par; n++)
        {
            par[n] = ps_huff_dec(ld, t_huff);
        }
    } else {
        par[0] = ps_huff_dec(ld, f_huff);

        for (n = 1; n < nr_par; n++)
        {
            par[n] = ps_huff_dec(ld, f_huff);
        }
    }
}

static INLINE int8_t ps_huff_dec(bitfile *ld, ps_huff_tab t_huff)
{
    uint8_t bit;
    int8_t index = 0;

    while (index >= 0)
    {
        bit = (uint8_t)faad_get1bit(ld);
        index = t_huff[index][bit];
    }

    return index + 31;
}

#endif
