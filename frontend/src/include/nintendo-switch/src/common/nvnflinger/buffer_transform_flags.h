

#pragma once

#include "common/common_funcs.h"
#include "common/common_types.h"

namespace Service::android {

enum class BufferTransformFlags : u32 {
    Unset = 0x00,
    FlipH = 0x01,
    FlipV = 0x02,
    Rotate90 = 0x04,
    Rotate180 = 0x03,
    Rotate270 = 0x07,
};
DECLARE_ENUM_FLAG_OPERATORS(BufferTransformFlags);

}
