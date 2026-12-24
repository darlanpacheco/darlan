

#pragma once

#include "core/hle_service_fatal/fatal.h"

namespace Service::Fatal {

class Fatal_U final : public Module::Interface {
public:
    explicit Fatal_U(std::shared_ptr<Module> module_, Core::System& system_);
    ~Fatal_U() override;
};

}
