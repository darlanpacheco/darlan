

#ifndef RVLCBIT_H
#define RVLCBIT_H

#include "rvlc.h"

UCHAR rvlcReadBitFromBitstream(HANDLE_FDK_BITSTREAM bs, const INT bsAnchor,
                               INT *pPosition, UCHAR readDirection);

#endif
