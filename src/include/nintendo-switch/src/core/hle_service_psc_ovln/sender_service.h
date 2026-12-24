

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/service.h"

namespace Service::PSC {

class ISender;

class ISenderService final : public ServiceFramework<ISenderService> {
public:
    explicit ISenderService(Core::System& system_);
    ~ISenderService() override;

private:
    Result OpenSender(Out<SharedPointer<ISender>> out_sender, u32 sender_id,
                      std::array<u64, 2> data);
};

}
