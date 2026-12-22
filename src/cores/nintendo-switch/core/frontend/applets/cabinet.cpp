

#include "common/logging.h"
#include "core/frontend/applets/cabinet.h"

#include <thread>

namespace Core::Frontend {

CabinetApplet::~CabinetApplet() = default;

void DefaultCabinetApplet::Close() const {}

void DefaultCabinetApplet::ShowCabinetApplet(
    const CabinetCallback& callback, const CabinetParameters& parameters,
    std::shared_ptr<Service::NFC::NfcDevice> nfp_device) const {
    LOG_WARNING(Service_AM, "(STUBBED) called");
    callback(false, {});
}

}
