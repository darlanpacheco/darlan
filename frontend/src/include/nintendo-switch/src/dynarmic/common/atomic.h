

#pragma once

#include "common/common_types.h"

namespace Dynarmic::Atomic {

inline u32 Load(volatile u32* ptr) {
    return __atomic_load_n(ptr, __ATOMIC_SEQ_CST);
}

inline void Or(volatile u32* ptr, u32 value) {
    __atomic_or_fetch(ptr, value, __ATOMIC_SEQ_CST);
}

inline void And(volatile u32* ptr, u32 value) {
    __atomic_and_fetch(ptr, value, __ATOMIC_SEQ_CST);
}

inline u32 Exchange(volatile u32* ptr, u32 value) {
    return __atomic_exchange_n(ptr, value, __ATOMIC_SEQ_CST);
}

inline void Barrier() {
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
}

}
