
#include "core/hle/service/cmif_serialization.h"
#include "core/hle/service/ns/async_result.h"

#include <cstring>

namespace Service::NS {

IAsyncResult::IAsyncResult(Core::System& system_, Service::Event* event_)
    : ServiceFramework{system_, "nn::ns::detail::IAsyncResult"}, event{event_} {
    static const FunctionInfo functions[] = {
        {0, nullptr, "Get"},
        {1, D<&IAsyncResult::Cancel>, "Cancel"},
        {2, nullptr, "GetErrorContext"},
    };

    RegisterHandlers(functions);
}

IAsyncResult::~IAsyncResult() = default;

Result IAsyncResult::Cancel() {
    LOG_DEBUG(Service_NS, "called");
    if (event != nullptr) {
        event->Signal(system.Kernel());
    }

    R_SUCCEED();
}

}
