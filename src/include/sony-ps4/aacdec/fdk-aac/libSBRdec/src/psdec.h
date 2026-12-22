

#ifndef PSDEC_H
#define PSDEC_H

#include "sbrdecoder.h"
#include "FDK_hybrid.h"

#include "FDK_decorrelate.h"


#include "FDK_bitstream.h"

#define SCAL_HEADROOM (2)

#define PS_EXTENSION_SIZE_BITS (4)
#define PS_EXTENSION_ESC_COUNT_BITS (8)

#define NO_QMF_CHANNELS (64)
#define MAX_NUM_COL (32)

#define NO_QMF_BANDS_HYBRID20 (3)
#define NO_SUB_QMF_CHANNELS (12)
#define HYBRID_FILTER_DELAY (6)

#define MAX_NO_PS_ENV (4 + 1)

#define NO_HI_RES_BINS (34)
#define NO_MID_RES_BINS (20)
#define NO_LOW_RES_BINS (10)

#define NO_HI_RES_IID_BINS (NO_HI_RES_BINS)
#define NO_HI_RES_ICC_BINS (NO_HI_RES_BINS)

#define NO_MID_RES_IID_BINS (NO_MID_RES_BINS)
#define NO_MID_RES_ICC_BINS (NO_MID_RES_BINS)

#define NO_LOW_RES_IID_BINS (NO_LOW_RES_BINS)
#define NO_LOW_RES_ICC_BINS (NO_LOW_RES_BINS)

#define SUBQMF_GROUPS (10)
#define QMF_GROUPS (12)


#define NO_IID_GROUPS (SUBQMF_GROUPS + QMF_GROUPS)

#define NO_IID_STEPS (7)
#define NO_IID_STEPS_FINE (15)
#define NO_ICC_STEPS (8)

#define NO_IID_LEVELS (2 * NO_IID_STEPS + 1)
#define NO_IID_LEVELS_FINE (2 * NO_IID_STEPS_FINE + 1)
#define NO_ICC_LEVELS (NO_ICC_STEPS)

#define FIXP_SQRT05 ((FIXP_DBL)0x5a827980)

struct PS_DEC_COEFFICIENTS {
  FIXP_DBL H11r[NO_IID_GROUPS];
  FIXP_DBL H12r[NO_IID_GROUPS];
  FIXP_DBL H21r[NO_IID_GROUPS];
  FIXP_DBL H22r[NO_IID_GROUPS];

  FIXP_DBL
  DeltaH11r[NO_IID_GROUPS];
  FIXP_DBL
  DeltaH12r[NO_IID_GROUPS];
  FIXP_DBL
  DeltaH21r[NO_IID_GROUPS];
  FIXP_DBL
  DeltaH22r[NO_IID_GROUPS];

  SCHAR
  aaIidIndexMapped[MAX_NO_PS_ENV]
                  [NO_HI_RES_IID_BINS];
  SCHAR
  aaIccIndexMapped[MAX_NO_PS_ENV]
                  [NO_HI_RES_ICC_BINS];
};

typedef enum { ppt_none = 0, ppt_mpeg = 1, ppt_drm = 2 } PS_PAYLOAD_TYPE;

typedef struct {
  UCHAR bPsHeaderValid;

  UCHAR bEnableIid;
  UCHAR bEnableIcc;
  UCHAR bEnableExt;

  UCHAR
  modeIid;
  UCHAR modeIcc;

  UCHAR freqResIid;
  UCHAR freqResIcc;

  UCHAR bFineIidQ;

  UCHAR bFrameClass;

  UCHAR noEnv;
  UCHAR aEnvStartStop[MAX_NO_PS_ENV + 1];

  SCHAR abIidDtFlag[MAX_NO_PS_ENV];
  SCHAR abIccDtFlag[MAX_NO_PS_ENV];

  SCHAR
  aaIidIndex[MAX_NO_PS_ENV]
            [NO_HI_RES_IID_BINS];
  SCHAR
  aaIccIndex[MAX_NO_PS_ENV]
            [NO_HI_RES_ICC_BINS];

} MPEG_PS_BS_DATA;

struct PS_DEC {
  SCHAR noSubSamples;
  SCHAR noChannels;

  SCHAR procFrameBased;

  PS_PAYLOAD_TYPE
  bPsDataAvail[(1) + 1];
  UCHAR psDecodedPrv;

  UCHAR bsLastSlot;
  UCHAR bsReadSlot;
  UCHAR processSlot;

  union {
    MPEG_PS_BS_DATA
    mpeg;
  } bsData[(1) + 1];

  shouldBeUnion {
    struct {
      SCHAR aIidPrevFrameIndex[NO_HI_RES_IID_BINS];
      SCHAR aIccPrevFrameIndex[NO_HI_RES_ICC_BINS];
      UCHAR
      bPrevFrameFineIidQ;
      UCHAR prevFreqResIid;
      UCHAR prevFreqResIcc;
      UCHAR lastUsb;

      FIXP_DBL pHybridAnaStatesLFdmx
          [2 * 13 * NO_QMF_BANDS_HYBRID20];
      FDK_ANA_HYB_FILTER hybridAnalysis;
      FDK_SYN_HYB_FILTER hybridSynthesis[2];

      DECORR_DEC apDecor;
      FIXP_DBL decorrBufferCplx[(2 * ((825) + (373)))];

      FIXP_DBL h11rPrev[NO_IID_GROUPS];
      FIXP_DBL h12rPrev[NO_IID_GROUPS];
      FIXP_DBL h21rPrev[NO_IID_GROUPS];
      FIXP_DBL h22rPrev[NO_IID_GROUPS];

      PS_DEC_COEFFICIENTS
      *pCoef;

    } mpeg;
  }
  specificTo;
};

typedef struct PS_DEC *HANDLE_PS_DEC;

int CreatePsDec(HANDLE_PS_DEC *h_PS_DEC, int aacSamplesPerFrame);

int DeletePsDec(HANDLE_PS_DEC *h_PS_DEC);

void PreparePsProcessing(HANDLE_PS_DEC h_ps_d,
                         const FIXP_DBL *const *const rIntBufferLeft,
                         const FIXP_DBL *const *const iIntBufferLeft,
                         const int scaleFactorLowBand);

void initSlotBasedRotation(HANDLE_PS_DEC h_ps_d, int env, int usb);

void ApplyPsSlot(
    HANDLE_PS_DEC h_ps_d,
    FIXP_DBL **rIntBufferLeft,
    FIXP_DBL **iIntBufferLeft,
    FIXP_DBL *rIntBufferRight,
    FIXP_DBL *iIntBufferRight,
    const int scaleFactorLowBand_no_ov, const int scaleFactorLowBand,
    const int scaleFactorHighBand, const int lsb, const int usb);

#endif
