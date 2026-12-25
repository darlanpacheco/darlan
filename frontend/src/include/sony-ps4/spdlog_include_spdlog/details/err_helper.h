
#pragma once

#include <chrono>
#include <exception>
#include <mutex>
#include <string>

#include "spdlog_include_spdlog/common.h"

namespace spdlog {
namespace details {
class SPDLOG_API err_helper {
    err_handler custom_err_handler_;
    std::chrono::steady_clock::time_point last_report_time_;
    mutable std::mutex mutex_;

public:
    err_helper() = default;
    ~err_helper() = default;
    err_helper(const err_helper& other);
    err_helper(err_helper&& other) noexcept;
    void handle_ex(const std::string& origin, const source_loc& loc, const std::exception& ex) noexcept;
    void handle_unknown_ex(const std::string& origin, const source_loc& loc) noexcept;
    void set_err_handler(err_handler handler);
};
}
}
