

#include "core/hle/service/os/event.h"
#include "core/hle/service/vi/vsync_manager.h"

namespace Service::VI {

VsyncManager::VsyncManager() = default;
VsyncManager::~VsyncManager() = default;

void VsyncManager::SignalVsync(Kernel::KernelCore& kernel) {
    for (auto* event : m_vsync_events) {
        event->Signal(kernel);
    }
}

}
