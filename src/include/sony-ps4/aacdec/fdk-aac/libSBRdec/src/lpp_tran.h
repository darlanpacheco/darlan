


#ifndef LPP_TRAN_H
#define LPP_TRAN_H

#include "sbrdecoder.h"
#include "hbe.h"
#include "qmf.h"

#define QMF_OUT_SCALE 8


#define MAX_NOISE_ENVELOPES 2
#define MAX_NOISE_COEFFS 5
#define MAX_NUM_NOISE_VALUES (MAX_NOISE_ENVELOPES * MAX_NOISE_COEFFS)
#define MAX_NUM_LIMITERS 12

#define MAX_ENVELOPES_LEGACY 5
#define MAX_ENVELOPES_USAC 8
#define MAX_ENVELOPES MAX_ENVELOPES_USAC

#define MAX_FREQ_COEFFS_DUAL_RATE 48
#define MAX_FREQ_COEFFS_QUAD_RATE 56
#define MAX_FREQ_COEFFS MAX_FREQ_COEFFS_QUAD_RATE

#define MAX_FREQ_COEFFS_FS44100 35
#define MAX_FREQ_COEFFS_FS48000 32

#define MAX_NUM_ENVELOPE_VALUES (MAX_ENVELOPES * MAX_FREQ_COEFFS)

#define MAX_GAIN_EXP 34
#define MAX_GAIN_CONCEAL_EXP 1

#define LPC_ORDER 2

#define MAX_INVF_BANDS MAX_NOISE_COEFFS

#define MAX_NUM_PATCHES 6
#define SHIFT_START_SB 1

typedef enum {
  INVF_OFF = 0,
  INVF_LOW_LEVEL,
  INVF_MID_LEVEL,
  INVF_HIGH_LEVEL,
  INVF_SWITCHED
} INVF_MODE;

typedef struct {
  UCHAR sourceStartBand;
  UCHAR
  sourceStopBand;
  UCHAR guardStartBand;
  UCHAR
  targetStartBand;
  UCHAR targetBandOffs;
  UCHAR numBandsInPatch;
} PATCH_PARAM;

typedef struct {
  FIXP_DBL off;
  FIXP_DBL transitionLevel;
  FIXP_DBL lowLevel;
  FIXP_DBL midLevel;
  FIXP_DBL highLevel;
} WHITENING_FACTORS;

typedef struct {
  UCHAR nCols;
  UCHAR noOfPatches;
  UCHAR lbStartPatching;
  UCHAR lbStopPatching;
  UCHAR bwBorders[MAX_NUM_NOISE_VALUES];

  PATCH_PARAM
  patchParam[MAX_NUM_PATCHES + 1];
  WHITENING_FACTORS
  whFactors;
  UCHAR overlap;
} TRANSPOSER_SETTINGS;

typedef struct {
  TRANSPOSER_SETTINGS *pSettings;
  FIXP_DBL
  bwVectorOld[MAX_NUM_PATCHES];
  FIXP_DBL lpcFilterStatesRealLegSBR[LPC_ORDER + (3 * (4))][(
      32)];

  FIXP_DBL lpcFilterStatesImagLegSBR[LPC_ORDER + (3 * (4))][(
      32)];

  FIXP_DBL lpcFilterStatesRealHBE[LPC_ORDER + (3 * (4))][(
      64)];
  FIXP_DBL lpcFilterStatesImagHBE[LPC_ORDER + (3 * (4))][(
      64)];
} SBR_LPP_TRANS;

typedef SBR_LPP_TRANS *HANDLE_SBR_LPP_TRANS;

void lppTransposer(HANDLE_SBR_LPP_TRANS hLppTrans,
                   QMF_SCALE_FACTOR *sbrScaleFactor, FIXP_DBL **qmfBufferReal,

                   FIXP_DBL *degreeAlias, FIXP_DBL **qmfBufferImag,
                   const int useLP, const int fPreWhitening,
                   const int v_k_master0, const int timeStep,
                   const int firstSlotOffset, const int lastSlotOffset,
                   const int nInvfBands, INVF_MODE *sbr_invf_mode,
                   INVF_MODE *sbr_invf_mode_prev);

void lppTransposerHBE(
    HANDLE_SBR_LPP_TRANS hLppTrans,
    HANDLE_HBE_TRANSPOSER hQmfTransposer,
    QMF_SCALE_FACTOR *sbrScaleFactor,
    FIXP_DBL **qmfBufferReal,
    FIXP_DBL **qmfBufferImag,
    const int timeStep,
    const int firstSlotOffs,
    const int lastSlotOffs,
    const int nInvfBands,
    INVF_MODE *sbr_invf_mode,
    INVF_MODE *sbr_invf_mode_prev
);

SBR_ERROR
createLppTransposer(HANDLE_SBR_LPP_TRANS hLppTrans,
                    TRANSPOSER_SETTINGS *pSettings, const int highBandStartSb,
                    UCHAR *v_k_master, const int numMaster, const int usb,
                    const int timeSlots, const int nCols, UCHAR *noiseBandTable,
                    const int noNoiseBands, UINT fs, const int chan,
                    const int overlap);

SBR_ERROR
resetLppTransposer(HANDLE_SBR_LPP_TRANS hLppTrans, UCHAR highBandStartSb,
                   UCHAR *v_k_master, UCHAR numMaster, UCHAR *noiseBandTable,
                   UCHAR noNoiseBands, UCHAR usb, UINT fs);

#endif
