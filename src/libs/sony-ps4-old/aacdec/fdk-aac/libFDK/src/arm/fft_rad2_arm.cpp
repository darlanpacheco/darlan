

#ifndef __FFT_RAD2_CPP__
#error \
    "Do not compile this file separately. It is included on demand from fft_rad2.cpp"
#endif

#ifndef FUNCTION_dit_fft
#if defined(SINETABLE_16BIT)

#define FUNCTION_dit_fft
#if defined(FUNCTION_dit_fft)

void dit_fft(FIXP_DBL *x, const INT ldn, const FIXP_STP *trigdata,
             const INT trigDataSize) {
  const INT n = 1 << ldn;
  INT i;

  scramble(x, n);

  for (i = 0; i < n * 2; i += 8) {
    FIXP_DBL a00, a10, a20, a30;
    a00 = (x[i + 0] + x[i + 2]) >> 1;
    a10 = (x[i + 4] + x[i + 6]) >> 1;
    a20 = (x[i + 1] + x[i + 3]) >> 1;
    a30 = (x[i + 5] + x[i + 7]) >> 1;

    x[i + 0] = a00 + a10;
    x[i + 4] = a00 - a10;
    x[i + 1] = a20 + a30;
    x[i + 5] = a20 - a30;

    a00 = a00 - x[i + 2];
    a10 = a10 - x[i + 6];
    a20 = a20 - x[i + 3];
    a30 = a30 - x[i + 7];

    x[i + 2] = a00 + a30;
    x[i + 6] = a00 - a30;
    x[i + 3] = a20 - a10;
    x[i + 7] = a20 + a10;
  }

  INT mh = 1 << 1;
  INT ldm = ldn - 2;
  INT trigstep = trigDataSize;

  do {
    const FIXP_STP *pTrigData = trigdata;
    INT j;

    mh <<= 1;
    trigstep >>= 1;

    FDK_ASSERT(trigstep > 0);

    {
      FIXP_DBL *xt1 = x;
      int r = n;

      do {
        FIXP_DBL *xt2 = xt1 + (mh << 1);
        FIXP_DBL vr, vi, ur, ui;

        vi = xt2[1] >> 1;
        vr = xt2[0] >> 1;

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur + vr;
        xt1[1] = ui + vi;

        xt2[0] = ur - vr;
        xt2[1] = ui - vi;

        xt1 += mh;
        xt2 += mh;

        vr = xt2[1] >> 1;
        vi = xt2[0] >> 1;

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur + vr;
        xt1[1] = ui - vi;

        xt2[0] = ur - vr;
        xt2[1] = ui + vi;

        xt1 = xt2 + mh;
      } while ((r = r - (mh << 1)) != 0);
    }
    for (j = 4; j < mh; j += 4) {
      FIXP_DBL *xt1 = x + (j >> 1);
      FIXP_SPK cs;
      int r = n;

      pTrigData += trigstep;
      cs = *pTrigData;

      do {
        FIXP_DBL *xt2 = xt1 + (mh << 1);
        FIXP_DBL vr, vi, ur, ui;

        cplxMultDiv2(&vi, &vr, xt2[1], xt2[0], cs);

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur + vr;
        xt1[1] = ui + vi;

        xt2[0] = ur - vr;
        xt2[1] = ui - vi;

        xt1 += mh;
        xt2 += mh;

        cplxMultDiv2(&vr, &vi, xt2[1], xt2[0], cs);

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur + vr;
        xt1[1] = ui - vi;

        xt2[0] = ur - vr;
        xt2[1] = ui + vi;

        xt1 = xt1 - (j);
        xt2 = xt1 + (mh << 1);

        cplxMultDiv2(&vi, &vr, xt2[0], xt2[1], cs);

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur + vr;
        xt1[1] = ui - vi;

        xt2[0] = ur - vr;
        xt2[1] = ui + vi;

        xt1 += mh;
        xt2 += mh;

        cplxMultDiv2(&vr, &vi, xt2[0], xt2[1], cs);

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur - vr;
        xt1[1] = ui - vi;

        xt2[0] = ur + vr;
        xt2[1] = ui + vi;

        xt1 = xt2 + (j);
      } while ((r = r - (mh << 1)) != 0);
    }
    {
      FIXP_DBL *xt1 = x + (mh >> 1);
      int r = n;

      do {
        FIXP_DBL *xt2 = xt1 + (mh << 1);
        FIXP_DBL vr, vi, ur, ui;

        cplxMultDiv2(&vi, &vr, xt2[1], xt2[0], STC(0x5a82799a),
                     STC(0x5a82799a));

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur + vr;
        xt1[1] = ui + vi;

        xt2[0] = ur - vr;
        xt2[1] = ui - vi;

        xt1 += mh;
        xt2 += mh;

        cplxMultDiv2(&vr, &vi, xt2[1], xt2[0], STC(0x5a82799a),
                     STC(0x5a82799a));

        ur = xt1[0] >> 1;
        ui = xt1[1] >> 1;

        xt1[0] = ur + vr;
        xt1[1] = ui - vi;

        xt2[0] = ur - vr;
        xt2[1] = ui + vi;

        xt1 = xt2 + mh;
      } while ((r = r - (mh << 1)) != 0);
    }
  } while (--ldm != 0);
}

#endif

#endif

#endif
