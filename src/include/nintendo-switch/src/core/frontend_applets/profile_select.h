
#pragma once

#include <functional>
#include <optional>

#include "common/uuid.h"
#include "core/frontend_applets/applet.h"
#include "core/hle_service_am_frontend/applet_profile_select.h"

namespace Core::Frontend {

struct ProfileSelectParameters {
    Service::AM::Frontend::UiMode mode;
    std::array<Common::UUID, 8> invalid_uid_list;
    Service::AM::Frontend::UiSettingsDisplayOptions display_options;
    Service::AM::Frontend::UserSelectionPurpose purpose;
};

class ProfileSelectApplet : public Applet {
public:
    using SelectProfileCallback = std::function<void(std::optional<Common::UUID>)>;

    virtual ~ProfileSelectApplet();

    virtual void SelectProfile(SelectProfileCallback callback,
                               const ProfileSelectParameters& parameters) const = 0;
};

class DefaultProfileSelectApplet final : public ProfileSelectApplet {
public:
    void Close() const override;
    void SelectProfile(SelectProfileCallback callback,
                       const ProfileSelectParameters& parameters) const override;
};

}
