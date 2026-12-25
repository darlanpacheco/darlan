

#include "core/hle_service/cmif_serialization.h"
#include "core/hle_service_olsc/native_handle_holder.h"

#include "core/hle_kernel/k_event.h"
#include "core/hle_kernel/k_readable_event.h"

namespace Service::OLSC {

INativeHandleHolder::INativeHandleHolder(Core::System& system_)
    : ServiceFramework{system_, "INativeHandleHolder"}, service_context{system_, "OLSC"} {
    event = service_context.CreateEvent("OLSC::INativeHandleHolder");
    static const FunctionInfo functions[] = {
        {0, D<&INativeHandleHolder::GetNativeHandle>, "GetNativeHandle"},
    };

    RegisterHandlers(functions);
}

INativeHandleHolder::~INativeHandleHolder() {
    service_context.CloseEvent(event);
    event = nullptr;
}

Result INativeHandleHolder::GetNativeHandle(OutCopyHandle<Kernel::KReadableEvent> out_event) {
    LOG_WARNING(Service_OLSC, "(STUBBED) called");
    if (event) {
        event->Signal(system.Kernel());
        *out_event = std::addressof(event->GetReadableEvent());
    } else {
        *out_event = nullptr;
    }
    R_SUCCEED();
}

}
