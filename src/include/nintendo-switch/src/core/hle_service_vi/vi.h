

#pragma once

#include "common/polyfill_thread.h"

namespace Core {
class System;
}

namespace Service::VI {

void LoopProcess(Core::System& system, std::stop_token token);

}
