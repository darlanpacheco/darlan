
#include "core/hle_kernel/k_spin_lock.h"

namespace Kernel {

void KSpinLock::Lock() {
    m_lock.lock();
}

void KSpinLock::Unlock() {
    m_lock.unlock();
}

bool KSpinLock::TryLock() {
    return m_lock.try_lock();
}

}
