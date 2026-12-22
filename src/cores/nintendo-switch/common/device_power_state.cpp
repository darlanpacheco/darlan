
#include "common/device_power_state.h"

#include <fstream>
#include <string>
#include <dirent.h>

namespace Common {

    PowerStatus GetPowerStatus()
    {
        PowerStatus info;

        const char* battery_path = "/sys/class/power_supply/BAT0/";

        std::ifstream capFile(std::string(battery_path) + "capacity");
        if (capFile) {
            capFile >> info.percentage;
        }
        else {
            info.has_battery = false;
        }

        std::ifstream statFile(std::string(battery_path) + "status");
        if (statFile) {
            std::string status;
            std::getline(statFile, status);
            info.charging = (status == "Charging");
        }

        return info;
    }
}
