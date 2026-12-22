

#pragma once

#include "common/common_types.h"

namespace Dynarmic::Common::Crypto::CRC32 {

u32 ComputeCRC32Castagnoli(u32 crc, u64 value, int length);

u32 ComputeCRC32ISO(u32 crc, u64 value, int length);

}
