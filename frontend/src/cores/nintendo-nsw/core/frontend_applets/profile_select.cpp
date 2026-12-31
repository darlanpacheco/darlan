
#include "common/settings.h"
#include "core/frontend_applets/profile_select.h"
#include "core/hle_service_acc/profile_manager.h"

namespace Core::Frontend {

ProfileSelectApplet::~ProfileSelectApplet() = default;

void DefaultProfileSelectApplet::Close() const {}

void DefaultProfileSelectApplet::SelectProfile(SelectProfileCallback callback,
                                               const ProfileSelectParameters& parameters) const {
    Service::Account::ProfileManager manager;
    callback(manager.GetUser(Settings::values.current_user.GetValue()).value_or(Common::UUID{}));
    LOG_INFO(Service_ACC, "called, selecting current user instead of prompting...");
}

}
