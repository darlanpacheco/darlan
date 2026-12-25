
#pragma once

#include "input_common/input_engine.h"

namespace InputCommon {

class Keyboard final : public InputEngine {
public:
    explicit Keyboard(std::string input_engine_);

    void PressKey(int key_code);

    void ReleaseKey(int key_code);

    void PressKeyboardKey(int key_index);

    void ReleaseKeyboardKey(int key_index);

    void SetKeyboardModifiers(int key_modifiers);

    void ReleaseAllKeys();

    std::vector<Common::ParamPackage> GetInputDevices() const override;
};

}
