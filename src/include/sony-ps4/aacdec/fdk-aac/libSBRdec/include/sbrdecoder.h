

#ifndef SBRDECODER_H
#define SBRDECODER_H

#include "common_fix.h"

#include "FDK_bitstream.h"
#include "FDK_audio.h"

#include "FDK_qmf_domain.h"

#define SBR_DEBUG_EXTHLP \
  "\
--- SBR ---\n\
    0x00000010 Ancillary data and SBR-Header\n\
    0x00000020 SBR-Side info\n\
    0x00000040 Decoded SBR-bitstream data, e.g. envelope data\n\
    0x00000080 SBR-Bitstream statistics\n\
    0x00000100 Miscellaneous SBR-messages\n\
    0x00000200 SBR-Energies and gains in the adjustor\n\
    0x00000400 Fatal SBR errors\n\
    0x00000800 Transposer coefficients for inverse filtering\n\
"

#define CAPF_SBR_LP \
  0x00000001
#define CAPF_SBR_HQ                                                          \
  0x00000002
#define CAPF_SBR_DRM_BS                                                        \
  0x00000004
#define CAPF_SBR_CONCEALMENT                                                \
  0x00000008
#define CAPF_SBR_DRC                                                     \
  0x00000010
#define CAPF_SBR_PS_MPEG                                                     \
  0x00000020
#define CAPF_SBR_PS_DRM                                                     \
  0x00000040
#define CAPF_SBR_ELD_DOWNSCALE                                               \
  0x00000080
#define CAPF_SBR_HBEHQ                                                   \
  0x00000100

typedef enum {
  SBRDEC_OK = 0,
  SBRDEC_INVALID_ARGUMENT,
  SBRDEC_CREATE_ERROR,
  SBRDEC_NOT_INITIALIZED,
  SBRDEC_MEM_ALLOC_FAILED,
  SBRDEC_PARSE_ERROR,
  SBRDEC_UNSUPPORTED_CONFIG,
  SBRDEC_SET_PARAM_FAIL,
  SBRDEC_OUTPUT_BUFFER_TOO_SMALL
} SBR_ERROR;

typedef enum {
  SBR_SYSTEM_BITSTREAM_DELAY,
  SBR_QMF_MODE,
  SBR_LD_QMF_TIME_ALIGN,
  SBR_FLUSH_DATA,
  SBR_CLEAR_HISTORY,
  SBR_BS_INTERRUPTION
  ,
  SBR_SKIP_QMF
} SBRDEC_PARAM;

typedef struct SBR_DECODER_INSTANCE *HANDLE_SBRDECODER;

#ifdef __cplusplus
extern "C" {
#endif

SBR_ERROR sbrDecoder_Open(HANDLE_SBRDECODER *pSelf,
                          HANDLE_FDK_QMF_DOMAIN pQmfDomain);

SBR_ERROR sbrDecoder_InitElement(
    HANDLE_SBRDECODER self, const int sampleRateIn, const int sampleRateOut,
    const int samplesPerFrame, const AUDIO_OBJECT_TYPE coreCodec,
    const MP4_ELEMENT_ID elementID, const int elementIndex,
    const UCHAR harmonicSBR, const UCHAR stereoConfigIndex,
    const UCHAR configMode, UCHAR *configChanged, const INT downscaleFactor);

SBR_ERROR sbrDecoder_FreeMem(HANDLE_SBRDECODER *self);

INT sbrDecoder_Header(HANDLE_SBRDECODER self, HANDLE_FDK_BITSTREAM hBs,
                      const INT sampleRateIn, const INT sampleRateOut,
                      const INT samplesPerFrame,
                      const AUDIO_OBJECT_TYPE coreCodec,
                      const MP4_ELEMENT_ID elementID, const INT elementIndex,
                      const UCHAR harmonicSBR, const UCHAR stereoConfigIndex,
                      const UCHAR configMode, UCHAR *configChanged,
                      const INT downscaleFactor);

SBR_ERROR sbrDecoder_SetParam(HANDLE_SBRDECODER self, const SBRDEC_PARAM param,
                              const INT value);

SBR_ERROR sbrDecoder_drcFeedChannel(HANDLE_SBRDECODER self, INT ch,
                                    UINT numBands, FIXP_DBL *pNextFact_mag,
                                    INT nextFact_exp,
                                    SHORT drcInterpolationScheme,
                                    UCHAR winSequence, USHORT *pBandTop);

void sbrDecoder_drcDisable(HANDLE_SBRDECODER self, INT ch);

SBR_ERROR sbrDecoder_Parse(HANDLE_SBRDECODER self, HANDLE_FDK_BITSTREAM hBs,
                           UCHAR *pDrmBsBuffer, USHORT drmBsBufferSize,
                           int *count, int bsPayLen, int crcFlag,
                           MP4_ELEMENT_ID prev_element, int element_index,
                           UINT acFlags, UINT acElFlags[]);

SBR_ERROR sbrDecoder_Apply(HANDLE_SBRDECODER self, LONG *input, LONG *timeData,
                           const int timeDataSize, int *numChannels,
                           int *sampleRate,
                           const FDK_channelMapDescr *const mapDescr,
                           const int mapIdx, const int coreDecodedOk,
                           UCHAR *psDecoded, const INT inDataHeadroom,
                           INT *outDataHeadroom);

SBR_ERROR sbrDecoder_Close(HANDLE_SBRDECODER *self);

INT sbrDecoder_GetLibInfo(LIB_INFO *info);

UINT sbrDecoder_GetDelay(const HANDLE_SBRDECODER self);

#ifdef __cplusplus
}
#endif

#endif
