

#include "common/logging.h"
#include "core/frontend/applets/mii_edit.h"

namespace Core::Frontend {

MiiEditApplet::~MiiEditApplet() = default;

void DefaultMiiEditApplet::Close() const {}

void DefaultMiiEditApplet::ShowMiiEdit(const MiiEditCallback& callback) const {
    LOG_WARNING(Service_AM, "(STUBBED) called");

    callback();
}

}
