

#include "core/hle_kernel/k_process.h"
#include "core/hle_service_am/process_holder.h"
#include "core/hle_service_os/process.h"

namespace Service::AM {

ProcessHolder::ProcessHolder(Applet& applet, Process& process)
    : MultiWaitHolder(process.GetHandle()), m_applet(applet), m_process(process) {}

ProcessHolder::~ProcessHolder() = default;

}
