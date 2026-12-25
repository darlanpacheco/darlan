

#include "common/logging.h"
#include "core/core.h"
#include "core/hle_kernel/physical_core.h"
#include "core/hle_kernel/svc.h"

namespace Kernel::Svc {

int32_t GetCurrentProcessorNumber(Core::System& system) {
    LOG_TRACE(Kernel_SVC, "called");
    return static_cast<int32_t>(system.CurrentPhysicalCore().CoreIndex());
}

int32_t GetCurrentProcessorNumber64(Core::System& system) {
    return GetCurrentProcessorNumber(system);
}

int32_t GetCurrentProcessorNumber64From32(Core::System& system) {
    return GetCurrentProcessorNumber(system);
}

}
