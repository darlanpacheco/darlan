
#pragma once

#include <filesystem>

#ifdef _WIN32
    #define SPDLOG_FILENAME_T_INNER(s) L##s
    #define SPDLOG_FILENAME_T(s) SPDLOG_FILENAME_T_INNER(s)
#else
    #define SPDLOG_FILENAME_T(s) s
#endif

namespace spdlog {
using filename_t = std::filesystem::path;
}
