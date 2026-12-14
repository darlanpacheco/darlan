
#pragma once

#include "common/types.h"

struct AVFrame;

namespace Libraries::Videodec {

void CopyNV12Data(u8* dst, u64 max_size, const AVFrame& src);

}
