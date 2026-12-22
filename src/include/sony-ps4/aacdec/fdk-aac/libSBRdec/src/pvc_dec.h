

#ifndef PVC_DEC_H
#define PVC_DEC_H

#include "common_fix.h"

#define PVC_DIVMODE_BITS 3
#define PVC_REUSEPVCID_BITS 1
#define PVC_PVCID_BITS 7
#define PVC_GRIDINFO_BITS 1

#define MAX_PVC_ENVELOPES 2
#define PVC_NTIMESLOT 16
#define PVC_NBLOW 3

#define PVC_NBHIGH_MODE1 8
#define PVC_NBHIGH_MODE2 6
#define PVC_NBHIGH_MAX (PVC_NBHIGH_MODE1)
#define PVC_NS_MAX 16

typedef struct {
  UCHAR kx_last;
  UCHAR pvc_mode_last;
  UCHAR Esg_slot_index;
  UCHAR pvcBorder0;
  FIXP_DBL Esg[PVC_NS_MAX][PVC_NBLOW];
} PVC_STATIC_DATA;

typedef struct {
  UCHAR pvc_mode;
  UCHAR pvcBorder0;
  UCHAR kx;
  UCHAR RATE;
  UCHAR ns;
  const UCHAR
      *pPvcID;
  UCHAR pastEsgSlotsAvail;
  const FIXP_SGL *pSCcoeffs;
  SCHAR
  sg_offset_low[PVC_NBLOW + 1];
  SCHAR sg_offset_high_kx[PVC_NBHIGH_MAX + 1];
  UCHAR nbHigh;
  const SCHAR *pScalingCoef;
  const UCHAR *pPVCTab1;
  const UCHAR *pPVCTab2;
  const UCHAR *pPVCTab1_dp;
  FIXP_DBL predEsg[PVC_NTIMESLOT]
                  [PVC_NBHIGH_MAX];
  int predEsg_exp[PVC_NTIMESLOT];
  int predEsg_expMax;
} PVC_DYNAMIC_DATA;

int pvcInitFrame(PVC_STATIC_DATA *pPvcStaticData,
                 PVC_DYNAMIC_DATA *pPvcDynamicData, const UCHAR pvcMode,
                 const UCHAR ns, const int RATE, const int kx,
                 const int pvcBorder0, const UCHAR *pPvcID);

void pvcDecodeFrame(PVC_STATIC_DATA *pPvcStaticData,
                    PVC_DYNAMIC_DATA *pPvcDynamicData, FIXP_DBL **qmfBufferReal,
                    FIXP_DBL **qmfBufferImag, const int overlap,
                    const int qmfExponentOverlap, const int qmfExponentCurrent);

void pvcDecodeTimeSlot(PVC_STATIC_DATA *pPvcStaticData,
                       PVC_DYNAMIC_DATA *pPvcDynamicData,
                       FIXP_DBL **qmfSlotReal, FIXP_DBL **qmfSlotImag,
                       const int qmfExponent, const int pvcBorder0,
                       const int timeSlotNumber, FIXP_DBL predictedEsgSlot[],
                       int *predictedEsg_exp);

void pvcEndFrame(PVC_STATIC_DATA *pPvcStaticData,
                 PVC_DYNAMIC_DATA *pPvcDynamicData);

void expandPredEsg(const PVC_DYNAMIC_DATA *pPvcDynamicData, const int timeSlot,
                   const int lengthOutputVector, FIXP_DBL *pOutput,
                   SCHAR *pOutput_exp);

#endif
