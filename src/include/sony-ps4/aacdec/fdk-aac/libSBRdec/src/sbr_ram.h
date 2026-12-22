

#ifndef SBR_RAM_H
#define SBR_RAM_H

#include "sbrdecoder.h"

#include "env_extr.h"
#include "sbr_dec.h"

#define SBRDEC_MAX_CH_PER_ELEMENT (2)

#define FRAME_OK (0)
#define FRAME_ERROR (1)
#define FRAME_ERROR_ALLSLOTS (2)

typedef struct {
  SBR_CHANNEL *pSbrChannel[SBRDEC_MAX_CH_PER_ELEMENT];
  TRANSPOSER_SETTINGS
  transposerSettings;
  HANDLE_FDK_BITSTREAM hBs;

  MP4_ELEMENT_ID
  elementID;
  int nChannels;

  UCHAR frameErrorFlag[(1) + 1];

  UCHAR useFrameSlot;
  UCHAR useHeaderSlot[(1) + 1];
} SBR_DECODER_ELEMENT;

struct SBR_DECODER_INSTANCE {
  SBR_DECODER_ELEMENT *pSbrElement[(8)];
  SBR_HEADER_DATA sbrHeader[(
      8)][(1) + 1];

  HANDLE_FDK_QMF_DOMAIN pQmfDomain;

  HANDLE_PS_DEC hParametricStereoDec;

  AUDIO_OBJECT_TYPE coreCodec;
  int numSbrElements;
  int numSbrChannels;
  INT sampleRateIn;
  INT sampleRateOut;
  USHORT codecFrameSize;
  UCHAR synDownsampleFac;
  INT downscaleFactor;
  UCHAR numDelayFrames;
  UCHAR harmonicSBR;
  UCHAR
  numFlushedFrames;

  UINT flags;

  INT sbrInDataHeadroom;
};

H_ALLOC_MEM(Ram_SbrDecElement, SBR_DECODER_ELEMENT)
H_ALLOC_MEM(Ram_SbrDecChannel, SBR_CHANNEL)
H_ALLOC_MEM(Ram_SbrDecoder, struct SBR_DECODER_INSTANCE)

H_ALLOC_MEM(Ram_sbr_QmfStatesSynthesis, FIXP_QSS)
H_ALLOC_MEM(Ram_sbr_OverlapBuffer, FIXP_DBL)

H_ALLOC_MEM(Ram_sbr_HBEOverlapBuffer, FIXP_DBL)

H_ALLOC_MEM(Ram_ps_dec, PS_DEC)

#endif
