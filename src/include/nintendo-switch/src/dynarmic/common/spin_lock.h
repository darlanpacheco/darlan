
#pragma once

namespace Dynarmic {

struct SpinLock {
    void Lock() noexcept;
    void Unlock() noexcept;
    volatile int storage = 0;
};

}
