

#pragma once

#include "common/common_types.h"

namespace Kernel {
using Handle = u32;
}

namespace Kernel::Svc {

enum PseudoHandle : Handle {
    CurrentThread = 0xFFFF8000,
    CurrentProcess = 0xFFFF8001,
};

}
