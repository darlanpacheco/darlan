
#pragma once

#include "common/common_types.h"

namespace AudioCore {

struct AudioBuffer {
    u64 start_timestamp;
    u64 end_timestamp;
    s64 played_timestamp;
    VAddr samples;
    u64 tag;
    u64 size;
};

}
