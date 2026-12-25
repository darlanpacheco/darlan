

#include "core/hle_service/cmif_serialization.h"
#include "core/hle_service_psc_ovln/sender.h"

namespace Service::PSC {

ISender::ISender(Core::System& system_) : ServiceFramework{system_, "ISender"} {
    static const FunctionInfo functions[] = {
        {0, D<&ISender::Send>, "Send"},
        {1, nullptr, "GetUnreceivedMessageCount"},
    };

    RegisterHandlers(functions);
}

ISender::~ISender() = default;

Result ISender::Send(const OverlayNotification& notification, MessageFlags flags) {
    std::string data;
    for (const auto m : notification) {
        data += std::format("{:016X} ", m);
    }

    LOG_WARNING(Service_PSC, "(STUBBED) called, flags={} notification={}", flags.raw, data);
    R_SUCCEED();
}

}
