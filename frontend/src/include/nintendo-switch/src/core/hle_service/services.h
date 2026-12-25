

#pragma once

#include "common/polyfill_thread.h"
#include "core/hle_service_sm/sm.h"

namespace Service {

class Services final {
public:
    explicit Services(std::shared_ptr<SM::ServiceManager>& sm, Core::System& system,
                      std::stop_token token);
    ~Services() = default;
};

}
