

#pragma once

#include "core/hle_service/cmif_types.h"
#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::LDN {
struct GroupInfo;

class ISfServiceMonitor final : public ServiceFramework<ISfServiceMonitor> {
public:
    explicit ISfServiceMonitor(Core::System& system_);
    ~ISfServiceMonitor() override;

private:
    Result Initialize(Out<u32> out_value);
    Result GetGroupInfo(OutLargeData<GroupInfo, BufferAttr_HipcAutoSelect> out_group_info,
                        GroupInfo in_group_info);
};

}
