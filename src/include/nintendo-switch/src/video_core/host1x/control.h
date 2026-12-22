

#pragma once

#include "common/common_types.h"

namespace Tegra::Host1x {

class Host1x;
class Nvdec;

class Control {
public:
    enum class Method : u32 {
        WaitSyncpt = 0x8,
        LoadSyncptPayload32 = 0x4e,
        WaitSyncpt32 = 0x50,
    };

    void ProcessMethod(Host1x& host1x, Method method, u32 argument);
    void Execute(Host1x& host1x, u32 data);

    u32 syncpoint_value{};
};

}
