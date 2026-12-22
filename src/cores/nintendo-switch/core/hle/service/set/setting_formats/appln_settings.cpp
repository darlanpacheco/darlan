

#include "core/hle/service/set/setting_formats/appln_settings.h"

namespace Service::Set {

ApplnSettings DefaultApplnSettings() {
    ApplnSettings settings{};

    settings.mii_author_id = Common::UUID::MakeDefault();

    return settings;
}

}
