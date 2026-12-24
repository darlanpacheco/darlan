

#pragma once

#include "core/hle_service/service.h"

namespace Service::NS {

class IDownloadTaskInterface final : public ServiceFramework<IDownloadTaskInterface> {
public:
    explicit IDownloadTaskInterface(Core::System& system_);
    ~IDownloadTaskInterface() override;

private:
    Result EnableAutoCommit();
    Result DisableAutoCommit();
};

}
