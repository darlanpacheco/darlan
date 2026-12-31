
#include "core/core.h"
#include "core/core_timing.h"
#include "core/hle_kernel/kernel.h"
#include "core/hle_kernel/svc.h"

namespace Kernel::Svc {

int64_t GetSystemTick(Core::System& system) {
    LOG_TRACE(Kernel_SVC, "called");

    return static_cast<int64_t>(system.CoreTiming().GetClockTicks());
}

int64_t GetSystemTick64(Core::System& system) {
    return GetSystemTick(system);
}

int64_t GetSystemTick64From32(Core::System& system) {
    return GetSystemTick(system);
}

}
