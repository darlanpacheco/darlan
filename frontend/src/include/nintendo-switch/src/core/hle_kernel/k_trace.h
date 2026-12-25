

#pragma once

#include "common/literals.h"

namespace Kernel {

using namespace Common::Literals;

constexpr bool IsKTraceEnabled = false;
constexpr std::size_t KTraceBufferSize = IsKTraceEnabled ? 16_MiB : 0;

}
