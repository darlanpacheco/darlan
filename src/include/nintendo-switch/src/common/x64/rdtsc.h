
#pragma once


#include "common/common_types.h"

namespace Common::X64 {

static inline u64 FencedRDTSC() {
    u64 eax;
    u64 edx;
    asm volatile("lfence\n\t"
                 "rdtsc\n\t"
                 "lfence\n\t"
                 : "=a"(eax), "=d"(edx));
    return (edx << 32) | eax;
}

u64 EstimateRDTSCFrequency();

}
