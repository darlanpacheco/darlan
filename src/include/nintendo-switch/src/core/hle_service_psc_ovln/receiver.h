

#pragma once

#include <map>
#include <memory>
#include <string>
#include "common/result.h"
#include "core/hle_service/cmif_types.h"
#include "core/hle_service/kernel_helpers.h"
#include "core/hle_service/service.h"
#include "core/hle_service_psc_ovln/ovln_types.h"

namespace Kernel {
class KReadableEvent;
}

namespace Service::PSC {

class IReceiver final : public ServiceFramework<IReceiver> {
public:
    explicit IReceiver(Core::System& system_);
    ~IReceiver() override;

    IReceiver(const IReceiver&) = delete;
    IReceiver& operator=(const IReceiver&) = delete;

private:
    Result AddSource(SourceName source_name);
    Result RemoveSource(SourceName source_name);
    Result GetReceiveEventHandle(OutCopyHandle<Kernel::KReadableEvent> out_event);
    Result Receive(Out<OverlayNotification> out_notification, Out<MessageFlags> out_flags);
    Result ReceiveWithTick(Out<OverlayNotification> out_notification, Out<MessageFlags> out_flags,
                           Out<u64> out_tick);

    KernelHelpers::ServiceContext service_context;
    Kernel::KEvent* receive_event;

    std::map<std::string, std::vector<std::pair<OverlayNotification, MessageFlags>>> message_sources;
};

}
