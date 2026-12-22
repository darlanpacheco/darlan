
#pragma once

#include "common/input.h"

namespace InputCommon {

class StickFromButton final : public Common::Input::Factory<Common::Input::InputDevice> {
public:
    std::unique_ptr<Common::Input::InputDevice> Create(const Common::ParamPackage& params) override;
};

}
