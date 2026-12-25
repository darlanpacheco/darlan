
#pragma once

#include <array>
#include <chrono>
#include <string>

namespace Common::TimeZone {

[[nodiscard]] const std::array<const char*, 46>& GetTimeZoneStrings();

[[nodiscard]] std::string GetDefaultTimeZone();

[[nodiscard]] std::chrono::seconds GetCurrentOffsetSeconds();

[[nodiscard]] std::string FindSystemTimeZone();

}
