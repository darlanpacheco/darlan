
#pragma once


#include <cassert>
#include <iterator>
#include <vector>

#include "common.h"
#include "details/err_helper.h"
#include "details/log_msg.h"
#include "sinks/sink.h"

namespace spdlog {

class SPDLOG_API logger {
public:
    explicit logger(std::string name)
        : name_(std::move(name)) {}

    template <typename It>
    logger(std::string name, It begin, It end)
        : name_(std::move(name)),
          sinks_(begin, end) {}

    logger(std::string name, sink_ptr single_sink)
        : logger(std::move(name), {std::move(single_sink)}) {}

    logger(std::string name, sinks_init_list sinks)
        : logger(std::move(name), sinks.begin(), sinks.end()) {}

    logger(const logger &other);
    logger(logger &&other) noexcept;

    ~logger() = default;

    template <typename... Args>
    void log(const source_loc &loc, level lvl, format_string_t<Args...> fmt, Args &&...args) noexcept {
        if (should_log(lvl)) {
            log_with_format_(loc, lvl, fmt, std::forward<Args>(args)...);
        }
    }

    template <typename... Args>
    void log(level lvl, format_string_t<Args...> fmt, Args &&...args) noexcept {
        if (should_log(lvl)) {
            log_with_format_(source_loc{}, lvl, fmt, std::forward<Args>(args)...);
        }
    }
    void log(const source_loc &loc, level lvl, string_view_t msg) noexcept {
        if (should_log(lvl)) {
            sink_it_(details::log_msg(loc, name_, lvl, msg));
        }
    }

    void log(level lvl, string_view_t msg) noexcept {
        if (should_log(lvl)) {
            sink_it_(details::log_msg(source_loc{}, name_, lvl, msg));
        }
    }

    void log(log_clock::time_point log_time, const source_loc &loc, level lvl, string_view_t msg) noexcept {
        if (should_log(lvl)) {
            sink_it_(details::log_msg(log_time, loc, name_, lvl, msg));
        }
    }

    template <typename... Args>
    void trace(format_string_t<Args...> fmt, Args &&...args) noexcept {
        log(level::trace, fmt, std::forward<Args>(args)...);
    }

    template <typename... Args>
    void debug(format_string_t<Args...> fmt, Args &&...args) noexcept {
        log(level::debug, fmt, std::forward<Args>(args)...);
    }

    template <typename... Args>
    void info(format_string_t<Args...> fmt, Args &&...args) noexcept {
        log(level::info, fmt, std::forward<Args>(args)...);
    }

    template <typename... Args>
    void warn(format_string_t<Args...> fmt, Args &&...args) noexcept {
        log(level::warn, fmt, std::forward<Args>(args)...);
    }

    template <typename... Args>
    void error(format_string_t<Args...> fmt, Args &&...args) noexcept {
        log(level::err, fmt, std::forward<Args>(args)...);
    }

    template <typename... Args>
    void critical(format_string_t<Args...> fmt, Args &&...args) noexcept {
        log(level::critical, fmt, std::forward<Args>(args)...);
    }

    void trace(string_view_t msg) noexcept { log(level::trace, msg); }
    void debug(string_view_t msg) noexcept { log(level::debug, msg); }
    void info(string_view_t msg) noexcept { log(level::info, msg); }
    void warn(string_view_t msg) noexcept { log(level::warn, msg); }
    void error(string_view_t msg) noexcept { log(level::err, msg); }
    void critical(string_view_t msg) noexcept { log(level::critical, msg); }

    [[nodiscard]] bool should_log(level msg_level) const noexcept { return msg_level >= level_.load(std::memory_order_relaxed); }

    [[nodiscard]] bool should_flush(const details::log_msg &msg) const noexcept {
        return (msg.log_level >= flush_level()) && (msg.log_level != level::off);
    }

    void set_level(level level);

    [[nodiscard]] level log_level() const noexcept;

    [[nodiscard]] const std::string &name() const noexcept;

    void set_formatter(std::unique_ptr<formatter> f);

    void set_pattern(std::string pattern, pattern_time_type time_type = pattern_time_type::local);

    void flush() noexcept;
    void flush_on(level level) noexcept;
    [[nodiscard]] level flush_level() const noexcept;

    [[nodiscard]] const std::vector<sink_ptr> &sinks() const noexcept;
    [[nodiscard]] std::vector<sink_ptr> &sinks() noexcept;

    void set_error_handler(err_handler);

    std::shared_ptr<logger> clone(std::string logger_name);

private:
    std::string name_;
    std::vector<sink_ptr> sinks_;
    atomic_level_t level_{level::info};
    atomic_level_t flush_level_{level::off};
    details::err_helper err_helper_;

    template <typename... Args>
    void log_with_format_(const source_loc &loc,
                          const level lvl,
                          const format_string_t<Args...> &format_string,
                          Args &&...args) noexcept {
        assert(should_log(lvl));
        try {
            memory_buf_t buf;
            fmt::vformat_to(std::back_inserter(buf), format_string, fmt::make_format_args(args...));
            sink_it_(details::log_msg(loc, name_, lvl, string_view_t(buf.data(), buf.size())));
        } catch (const std::exception &ex) {
            err_helper_.handle_ex(name_, loc, ex);
        } catch (...) {
            err_helper_.handle_unknown_ex(name_, loc);
        }
    }

    void sink_it_(const details::log_msg &msg) noexcept {
        assert(should_log(msg.log_level));
        for (auto &sink : sinks_) {
            if (sink->should_log(msg.log_level)) {
                try {
                    sink->log(msg);
                } catch (const std::exception &ex) {
                    err_helper_.handle_ex(name_, msg.source, ex);
                } catch (...) {
                    err_helper_.handle_unknown_ex(name_, msg.source);
                }
            }
        }
        if (should_flush(msg)) {
            flush_();
        }
    }
    void flush_() noexcept;
};

}
