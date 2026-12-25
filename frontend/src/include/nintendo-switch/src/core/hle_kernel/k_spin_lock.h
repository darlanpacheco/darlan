

#pragma once

#include <mutex>

#include "common/common_funcs.h"
#include "core/hle_kernel/k_scoped_lock.h"

namespace Kernel {

class KSpinLock : Common::NonCopyable, Common::NonMoveable {
public:
    explicit KSpinLock() = default;

    void Lock();
    void Unlock();
    bool TryLock();

private:
    std::mutex m_lock;
};

using KAlignedSpinLock = KSpinLock;
using KNotAlignedSpinLock = KSpinLock;

using KScopedSpinLock = KScopedLock<KSpinLock>;
using KScopedAlignedSpinLock = KScopedLock<KAlignedSpinLock>;
using KScopedNotAlignedSpinLock = KScopedLock<KNotAlignedSpinLock>;

}
