

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/service.h"

namespace Service::PSC {

class IReceiver;

class IReceiverService final : public ServiceFramework<IReceiverService> {
public:
    explicit IReceiverService(Core::System& system_);
    ~IReceiverService() override;

private:
    Result OpenReceiver(Out<SharedPointer<IReceiver>> out_receiver);
};

}
