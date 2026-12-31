
#pragma once

namespace Common {
struct PowerStatus {
    int percentage = -1;
    bool charging = false;
    bool has_battery = true;
};

PowerStatus GetPowerStatus();
}