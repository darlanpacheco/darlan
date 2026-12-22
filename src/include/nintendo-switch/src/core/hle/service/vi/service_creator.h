

#pragma once

#include <memory>

#include "common/common_types.h"

namespace Core {
class System;
}

union Result;

namespace Service::VI {

class Container;
class IApplicationDisplayService;
enum class Permission;
enum class Policy : u32;

Result GetApplicationDisplayService(
    std::shared_ptr<IApplicationDisplayService>* out_application_display_service,
    Core::System& system, std::shared_ptr<Container> container, Permission permission,
    Policy policy);

}
