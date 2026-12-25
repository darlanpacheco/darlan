
#include "common.h"
#include "structs.h"

#include "pns.h"


static void gen_rand_vector(real_t *spec, int16_t scale_factor, uint16_t size,
                            uint8_t sub,
                            uint32_t *__r1, uint32_t *__r2);


#ifdef FIXED_POINT

static real_t const pow2_table[] =
{
    COEF_CONST(1.0),
    COEF_CONST(1.18920711500272),
    COEF_CONST(1.41421356237310),
    COEF_CONST(1.68179283050743)
};

static real_t const mean_energy_table[] =
{
    COEF_CONST(0.0),
    COEF_CONST(1.7320508075688772),
    COEF_CONST(1.224744871391589),
    COEF_CONST(1.0),
    COEF_CONST(0.8660254037844386),
    COEF_CONST(0.7745966692414834),
    COEF_CONST(0.7071067811865476),
    COEF_CONST(0.6546536707079771),
    COEF_CONST(0.6123724356957945),
    COEF_CONST(0.5773502691896257),
    COEF_CONST(0.5477225575051661),
    COEF_CONST(0.5222329678670935),
    COEF_CONST(0.5),
    COEF_CONST(0.4803844614152614),
    COEF_CONST(0.4629100498862757),
    COEF_CONST(0.4472135954999579),
};
#endif

static INLINE void gen_rand_vector(real_t *spec, int16_t scale_factor, uint16_t size,
                                   uint8_t sub,
                                   uint32_t *__r1, uint32_t *__r2)
{
#ifndef FIXED_POINT
    uint16_t i;
    real_t energy = 0.0;
    (void)sub;

    scale_factor = min(max(scale_factor, -120), 120);

    for (i = 0; i < size; i++)
    {
        real_t tmp = (real_t)(int32_t)ne_rng(__r1, __r2);
        spec[i] = tmp;
        energy += tmp*tmp;
    }

    if (energy > 0)
    {
        real_t scale = (real_t)1.0/(real_t)sqrt(energy);
        scale *= (real_t)pow(2.0, 0.25 * scale_factor);
        for (i = 0; i < size; i++)
        {
            spec[i] *= scale;
        }
    }
#else
    uint16_t i;
    real_t scale;
    int32_t exp, frac;
    int32_t idx, mask;

    scale_factor -= 4 * sub;

    scale_factor = min(max(scale_factor, -(REAL_BITS * 4)), 52);

    exp = scale_factor >> 2;
    frac = scale_factor & 3;

    mask = (1 << (REAL_BITS + exp)) - 1;

    idx = size;
    scale = COEF_CONST(1);
    while (idx >= 16)
    {
        idx >>= 2;
        scale >>= 1;
    }
    scale = MUL_C(scale, mean_energy_table[idx]);
    if (frac)
        scale = MUL_C(scale, pow2_table[frac]);

    for (i = 0; i < size; i++)
    {
        real_t tmp = (int32_t)ne_rng(__r1, __r2);
        if (tmp < 0)
            tmp = -(tmp & mask);
        else
            tmp = (tmp & mask);
        spec[i] = MUL_C(tmp, scale);
    }
#endif
}

void pns_decode(ic_stream *ics_left, ic_stream *ics_right,
                real_t *spec_left, real_t *spec_right, uint16_t frame_len,
                uint8_t channel_pair, uint8_t object_type,
                uint32_t *__r1, uint32_t *__r2)
{
    uint8_t g, sfb, b;
    uint16_t begin, end;

    uint8_t group = 0;
    uint16_t nshort = frame_len >> 3;

    uint8_t sub = 0;

#ifdef FIXED_POINT
    if (object_type == LD)
    {
        sub = 9 ;
    } else {
        if (ics_left->window_sequence == EIGHT_SHORT_SEQUENCE)
            sub = 7 ;
        else
            sub = 10 ;
    }
#else
    (void)object_type;
#endif

    for (g = 0; g < ics_left->num_window_groups; g++)
    {
        for (b = 0; b < ics_left->window_group_length[g]; b++)
        {
            uint16_t base = group * nshort;
            for (sfb = 0; sfb < ics_left->max_sfb; sfb++)
            {
                uint32_t r1_dep = 0, r2_dep = 0;

                if (is_noise(ics_left, g, sfb))
                {
#ifdef LTP_DEC
                    ics_left->ltp.long_used[sfb] = 0;
                    ics_left->ltp2.long_used[sfb] = 0;
#endif

#ifdef MAIN_DEC
                    ics_left->pred.prediction_used[sfb] = 0;
#endif
                    begin = min(base + ics_left->swb_offset[sfb], frame_len);
                    end = min(base + ics_left->swb_offset[sfb+1], frame_len);

                    r1_dep = *__r1;
                    r2_dep = *__r2;

                    gen_rand_vector(&spec_left[begin],
                        ics_left->scale_factors[g][sfb], end - begin, sub, __r1, __r2);
                }

                if ((ics_right != NULL)
                    && is_noise(ics_right, g, sfb))
                {
#ifdef LTP_DEC
                    ics_right->ltp.long_used[sfb] = 0;
                    ics_right->ltp2.long_used[sfb] = 0;
#endif
#ifdef MAIN_DEC
                    ics_right->pred.prediction_used[sfb] = 0;
#endif

                    if (channel_pair && is_noise(ics_left, g, sfb) &&
                        (((ics_left->ms_mask_present == 1) &&
                        (ics_left->ms_used[g][sfb])) ||
                        (ics_left->ms_mask_present == 2)))
                    {

                        begin = min(base + ics_right->swb_offset[sfb], frame_len);
                        end = min(base + ics_right->swb_offset[sfb+1], frame_len);

                        gen_rand_vector(&spec_right[begin],
                            ics_right->scale_factors[g][sfb], end - begin, sub, &r1_dep, &r2_dep);

                    } else {
                        begin = min(base + ics_right->swb_offset[sfb], frame_len);
                        end = min(base + ics_right->swb_offset[sfb+1], frame_len);

                        gen_rand_vector(&spec_right[begin],
                            ics_right->scale_factors[g][sfb], end - begin, sub, __r1, __r2);
                    }
                }
            }
            group++;
        }
    }
}
