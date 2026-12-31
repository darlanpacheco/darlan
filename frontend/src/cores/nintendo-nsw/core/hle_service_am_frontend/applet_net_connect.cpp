
#include "common/assert.h"
#include "common/hex_util.h"
#include "common/logging.h"
#include "core/core.h"
#include "core/frontend_applets/net_connect.h"
#include "common/result.h"
#include "core/hle_service_am/am.h"
#include "core/hle_service_am/applet_data_broker.h"
#include "core/hle_service_am_frontend/applet_net_connect.h"
#include "core/hle_service_am_service/storage.h"
#include "core/reporter.h"

namespace Service::AM::Frontend {

NetConnect::NetConnect(Core::System& system_, std::shared_ptr<Applet> applet_, LibraryAppletMode applet_mode_, const Core::Frontend::NetConnectApplet& frontend_)
    : FrontendApplet{system_, applet_, applet_mode_}, frontend{frontend_} {}

NetConnect::~NetConnect() = default;

void NetConnect::Initialize() {
    FrontendApplet::Initialize();
    complete = false;
}

Result NetConnect::GetStatus() const {
    return ResultSuccess;
}

void NetConnect::ExecuteInteractive() {
    ASSERT_MSG(false, "Unexpected interactive applet data.");
}

void NetConnect::Execute() {
    if (complete)
        return;
}

Result NetConnect::RequestExit() {
    frontend.Close();
    R_SUCCEED();
}

}
