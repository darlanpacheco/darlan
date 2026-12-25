
#include "common.h"
#include "structs.h"

#include "syntax.h"
#include "is.h"

#ifdef FIXED_POINT
static real_t pow05_table[] = {
    COEF_CONST(1.0),
    COEF_CONST(0.84089641525371),
    COEF_CONST(0.70710678118655),
    COEF_CONST(0.59460355750136)
};
#endif

void is_decode(ic_stream *ics, ic_stream *icsr, real_t *l_spec, real_t *r_spec,
               uint16_t frame_len)
{
    uint8_t g, sfb, b;
    uint16_t i;
    real_t scale;
#ifdef FIXED_POINT
    int32_t exp, frac;
#endif

    uint16_t nshort = frame_len/8;
    uint8_t group = 0;

    for (g = 0; g < icsr->num_window_groups; g++)
    {
        for (b = 0; b < icsr->window_group_length[g]; b++)
        {
            for (sfb = 0; sfb < icsr->max_sfb; sfb++)
            {
                if (is_intensity(icsr, g, sfb))
                {
                    int16_t scale_factor = icsr->scale_factors[g][sfb];
#ifdef MAIN_DEC
                    ics->pred.prediction_used[sfb] = 0;
                    icsr->pred.prediction_used[sfb] = 0;
#endif

#ifndef FIXED_POINT
                    scale_factor = min(max(scale_factor, -120), 120);
                    scale = (real_t)pow(0.5, (0.25*scale_factor));
#else
                    scale_factor = min(max(scale_factor, -60), 60);
                    exp = scale_factor >> 2;
                    frac = scale_factor & 3;
                    scale = pow05_table[frac];
                    exp += COEF_BITS - REAL_BITS;
                    if (exp < 0)
                        scale <<= -exp;
                    else
                        scale >>= exp;
#endif

                    for (i = icsr->swb_offset[sfb]; i < min(icsr->swb_offset[sfb+1], ics->swb_offset_max); i++)
                    {
                        r_spec[(group*nshort)+i] = MUL_R(l_spec[(group*nshort)+i], scale);
                        if (is_intensity(icsr, g, sfb) != invert_intensity(ics, g, sfb))
                            r_spec[(group*nshort)+i] = -r_spec[(group*nshort)+i];
                    }
                }
            }
            group++;
        }
    }
}
