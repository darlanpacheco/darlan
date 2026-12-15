
#include <xmmintrin.h>
#include "common/assert.h"
#include "common/sx_lock.h"

constexpr u32 ASX_RETRIES = 10;
constexpr u32 ASX_LOOPS = 64;

namespace Common {

void SxLock::downgrade() {
    u64 x = raw;
    if (!(x & SharedWaiters) &&
        raw_atomic.compare_exchange_weak(x, SX_ONE_SHARER | Shared | (x & ExclusiveWaiters),
                                         std::memory_order_release)) {
        return;
    }

    x = raw;
    raw_atomic.store(SX_ONE_SHARER | Shared | (x & ExclusiveWaiters), std::memory_order_release);
    if (x & SharedWaiters) {
        raw_atomic.notify_all();
    }
}

void SxLock::xlock_hard(u64 tid) {
    u32 i, spintries = 0;

    if (IsXLocked()) {
        ASSERT(recursable);
        recurse++;
        raw_atomic |= Recursed;
        return;
    }

    const auto try_lock = [&] {
        u64 expected = SX_LOCK_UNLOCKED;
        return raw_atomic.compare_exchange_weak(expected, tid);
    };

    while (!try_lock()) {
        u64 x = raw;
        if (Sharers() && spintries < ASX_RETRIES) {
            spintries++;
            for (i = 0; i < ASX_LOOPS; i++) {
                x = raw;
                if (!(x & Shared) || !Sharers()) {
                    break;
                }
                _mm_pause();
            }
            if (i != ASX_LOOPS) {
                continue;
            }
        }

        x = raw;

        if (x == SX_LOCK_UNLOCKED) {
            continue;
        }

        if (x == (SX_LOCK_UNLOCKED | ExclusiveWaiters)) {
            u64 expected = SX_LOCK_UNLOCKED | ExclusiveWaiters;
            if (raw_atomic.compare_exchange_weak(expected, tid | ExclusiveWaiters,
                                                 std::memory_order_acquire)) {
                break;
            }
            continue;
        }

        if (!(x & ExclusiveWaiters)) {
            if (!raw_atomic.compare_exchange_weak(x, x | ExclusiveWaiters)) {
                continue;
            }
            x |= ExclusiveWaiters;
        }

        raw_atomic.wait(x);
    }
}

void SxLock::xunlock_hard(u64 tid) {
    if (IsXLocked() && recurse) {
        if ((--recurse) == 0) {
            raw_atomic &= ~Recursed;
        }
        return;
    }

    u64 x = SX_LOCK_UNLOCKED;

    if ((raw & SharedWaiters)) {
        x |= (raw & ExclusiveWaiters);
    }

    raw_atomic.store(x, std::memory_order_release);
    raw_atomic.notify_all();
}

void SxLock::slock_hard() {
    for (;;) {
        u64 x = raw;

        if (x & Shared) {
            u64 expected = x;
            if (raw_atomic.compare_exchange_weak(expected, x + SX_ONE_SHARER,
                                                 std::memory_order_acquire)) {
                break;
            }
            continue;
        }

        x = raw;

        if (x & Shared) {
            continue;
        }

        if (!(x & SharedWaiters)) {
            if (!raw_atomic.compare_exchange_weak(x, x | SharedWaiters)) {
                continue;
            }
            x |= SharedWaiters;
        }

        raw_atomic.wait(x);
    }
}

void SxLock::sunlock_hard() {
    for (;;) {
        u64 x = raw;

        if (Sharers() > 1) {
            u64 expected = x;
            if (raw_atomic.compare_exchange_weak(expected, x - SX_ONE_SHARER,
                                                 std::memory_order_release)) {
                break;
            }
            continue;
        }

        if (!(x & ExclusiveWaiters)) {
            u64 expected = SX_ONE_SHARER | Shared;
            if (raw_atomic.compare_exchange_weak(expected, SX_LOCK_UNLOCKED,
                                                 std::memory_order_release)) {
                break;
            }
            continue;
        }

        u64 expected = SX_ONE_SHARER | Shared | ExclusiveWaiters;
        if (!raw_atomic.compare_exchange_weak(expected, SX_LOCK_UNLOCKED)) {
            continue;
        }

        raw_atomic.notify_all();
        break;
    }
}

}