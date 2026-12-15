

#if defined(__mips_dsp)

#ifndef FUNCTION_getScalefactor_DBL
#define FUNCTION_getScalefactor_DBL
SCALE_INLINE
INT getScalefactor(const FIXP_DBL *vector,
                   INT len)
{
  INT i;
  FIXP_DBL maxVal = FL2FX_DBL(0.0f);

  for (i = len; i != 0; i--) {
    maxVal |= __builtin_mips_absq_s_w(*vector++);
  }

  return fixMax((INT)0, (CntLeadingZeros(maxVal) - 1));
}
#endif

#endif
