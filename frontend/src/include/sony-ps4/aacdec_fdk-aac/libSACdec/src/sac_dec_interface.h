

#ifndef SAC_DEC_INTERFACE_H
#define SAC_DEC_INTERFACE_H

#include "common_fix.h"
#include "FDK_audio.h"

#ifdef __cplusplus
extern "C" {
#endif

#include "sac_dec_errorcodes.h"
#include "sac_dec_ssc_struct.h"

typedef enum {
  DECODER_LEVEL_0 = 0,
  DECODER_LEVEL_6 = 6
} CFG_LEVEL;

typedef enum {
  OUTPUT_CHANNELS_DEFAULT,
  OUTPUT_CHANNELS_2_0,
  OUTPUT_CHANNELS_5_1
} CFG_RESTRICTION;

typedef enum {
  EXT_HQ_ONLY = 0,
  EXT_LP_ONLY = 1,
  EXT_HQ_AND_LP = 2
} CFG_EXTENT;

typedef enum {
  BINAURAL_NONE = -1
} CFG_BINAURAL;

typedef struct {
  CFG_LEVEL decoderLevel;
  CFG_EXTENT decoderMode;
  CFG_RESTRICTION maxNumOutputChannels;
  CFG_BINAURAL binauralMode;

} SPATIAL_DEC_CONFIG;

typedef enum {
  INPUTMODE_QMF = 1000,
  INPUTMODE_QMF_SBR = 1001,
  INPUTMODE_TIME = 1002
} SPATIALDEC_INPUT_MODE;

typedef enum {
  UPMIX_TYPE_BYPASS =
      -1,
  UPMIX_TYPE_NORMAL = 0

} SPATIAL_DEC_UPMIX_TYPE;

typedef struct {
  UCHAR outputMode;
  UCHAR blindEnable;
  UCHAR bypassMode;

  UCHAR concealMethod;
  UINT concealNumKeepFrames;
  UINT concealFadeOutSlopeLength;
  UINT concealFadeInSlopeLength;
  UINT concealNumReleaseFrames;

} SPATIALDEC_PARAM;

typedef enum {
  MPEGS_INIT_NONE = 0x00000000,

  MPEGS_INIT_CONFIG = 0x00000010,

  MPEGS_INIT_STATES_ANA_QMF_FILTER =
      0x00000100,
  MPEGS_INIT_STATES_SYN_QMF_FILTER =
      0x00000200,
  MPEGS_INIT_STATES_ANA_HYB_FILTER = 0x00000400,
  MPEGS_INIT_STATES_DECORRELATOR =
      0x00000800,
  MPEGS_INIT_STATES_M1M2 = 0x00002000,
  MPEGS_INIT_STATES_GES = 0x00004000,
  MPEGS_INIT_STATES_REVERB =
      0x00008000,
  MPEGS_INIT_STATES_PARAM =
      0x00020000,
  MPEGS_INIT_STATES_ERROR_CONCEALMENT =
      0x00080000,
  MPEGS_INIT_PARAMS_ERROR_CONCEALMENT = 0x00200000

} MPEGS_INIT_CTRL_FLAGS;

#define MASK_MPEGS_INIT_ALL_STATES (0x000FFF00)
#define MASK_MPEGS_INIT_ALL_PARAMS (0x00F00000)

typedef struct spatialDec_struct spatialDec, *HANDLE_SPATIAL_DEC;

typedef struct SPATIAL_BS_FRAME_struct SPATIAL_BS_FRAME;

typedef struct {
  UINT sizePersistent;
  UINT sizeFastPersistent;

} MEM_REQUIREMENTS;

#define PCM_MPS LONG
#define PCM_MPSF FIXP_DBL

#define FIXP_DBL2PCM_MPS(x) ((LONG)(x))


int FDK_SpatialDecCompareSpatialSpecificConfigHeader(
    SPATIAL_SPECIFIC_CONFIG *pSsc1, SPATIAL_SPECIFIC_CONFIG *pSsc2);

int FDK_SpatialDecInitDefaultSpatialSpecificConfig(
    SPATIAL_SPECIFIC_CONFIG *pSpatialSpecificConfig,
    AUDIO_OBJECT_TYPE coreCodec, int coreChannels, int samplingFreq,
    int nTimeSlots, int decoderLevel, int isBlind);

spatialDec *FDK_SpatialDecOpen(const SPATIAL_DEC_CONFIG *config,
                               int stereoConfigIndex);

void SpatialDecInitParserContext(spatialDec *self);

SACDEC_ERROR FDK_SpatialDecInit(spatialDec *self, SPATIAL_BS_FRAME *frame,
                                SPATIAL_SPECIFIC_CONFIG *pSpatialSpecificConfig,
                                int nQmfBands,
                                SPATIAL_DEC_UPMIX_TYPE const upmixType,
                                SPATIALDEC_PARAM *pUserParams,
                                UINT initFlags
);

SACDEC_ERROR SpatialDecApplyFrame(
    spatialDec *self, SPATIAL_BS_FRAME *frame, SPATIALDEC_INPUT_MODE inputMode,
    PCM_MPS *inData,
    FIXP_DBL **qmfInDataReal,
    FIXP_DBL **qmfInDataImag,
    PCM_MPS *pcmOutBuf,
    UINT nSamples, UINT *pControlFlags, int numInputChannels,
    const FDK_channelMapDescr *const mapDescr);

void SpatialDecChannelProperties(spatialDec *self,
                                 AUDIO_CHANNEL_TYPE channelType[],
                                 UCHAR channelIndices[],
                                 const FDK_channelMapDescr *const mapDescr);

void FDK_SpatialDecClose(spatialDec *self);

#ifdef __cplusplus
}
#endif

#endif
