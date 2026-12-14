

#define FUNCTION_CBlock_ScaleSpectralData_func1

static inline void CBlock_ScaleSpectralData_func1(
    FIXP_DBL *pSpectrum, int maxSfbs, const SHORT *RESTRICT BandOffsets,
    int SpecScale_window, const SHORT *RESTRICT pSfbScale, int window) {
  int band_offset = 0;
  for (int band = 0; band < maxSfbs; band++) {
    int runs = band_offset;
    band_offset = BandOffsets[band + 1];
    runs = band_offset - runs;
    FDK_ASSERT((runs & 3) == 0);
    int scale =
        fMin(DFRACT_BITS - 1, SpecScale_window - pSfbScale[window * 16 + band]);

    if (scale) {
      do {
        FIXP_DBL tmp0, tmp1, tmp2, tmp3;
        tmp0 = pSpectrum[0];
        tmp1 = pSpectrum[1];
        tmp2 = pSpectrum[2];
        tmp3 = pSpectrum[3];
        tmp0 >>= scale;
        tmp1 >>= scale;
        tmp2 >>= scale;
        tmp3 >>= scale;
        *pSpectrum++ = tmp0;
        *pSpectrum++ = tmp1;
        *pSpectrum++ = tmp2;
        *pSpectrum++ = tmp3;
      } while ((runs = runs - 4) != 0);
    } else {
      pSpectrum += runs;
    }
  }
}
