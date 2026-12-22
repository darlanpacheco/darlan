
#pragma once

#include <string>

namespace Common {

[[nodiscard]] std::string GetLastErrorMsg();

[[nodiscard]] std::string NativeErrorToString(int e);

}
