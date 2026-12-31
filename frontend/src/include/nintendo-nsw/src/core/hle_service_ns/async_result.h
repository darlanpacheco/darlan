
#include "core/hle_service/service.h"

namespace Service::NS {

class IAsyncResult final : public ServiceFramework<IAsyncResult> {
public:
    explicit IAsyncResult(Core::System& system_, Service::Event* event_);
    ~IAsyncResult() override;

private:
    Result Cancel();

    Service::Event* event{};
};

}