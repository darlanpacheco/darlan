
#pragma once

#include <ctime>
#include <tuple>

#include "../common.h"
#include "../filename_t.h"

namespace spdlog {
namespace details {
namespace os {

SPDLOG_API spdlog::log_clock::time_point now() noexcept;

SPDLOG_API std::tm localtime(const std::time_t &time_tt) noexcept;

SPDLOG_API std::tm localtime() noexcept;

SPDLOG_API std::tm gmtime(const std::time_t &time_tt) noexcept;

SPDLOG_API std::tm gmtime() noexcept;

#ifdef _WIN32
constexpr static const char *default_eol = "\r\n";
#else
constexpr static const char *default_eol = "\n";
#endif

SPDLOG_API bool fopen_s(FILE **fp, const filename_t &filename, const filename_t &mode);

SPDLOG_API size_t filesize(FILE *f);

SPDLOG_API int utc_minutes_offset(const std::tm &tm = details::os::localtime());

SPDLOG_API size_t _thread_id() noexcept;

SPDLOG_API size_t thread_id() noexcept;

SPDLOG_API void sleep_for_millis(unsigned int milliseconds) noexcept;

SPDLOG_API int pid() noexcept;

SPDLOG_API bool is_color_terminal() noexcept;

SPDLOG_API bool in_terminal(FILE *file) noexcept;

#if (defined _WIN32)
SPDLOG_API void wstr_to_utf8buf(wstring_view_t wstr, memory_buf_t &target);
SPDLOG_API void utf8_to_wstrbuf(string_view_t str, wmemory_buf_t &target);
#endif

SPDLOG_API std::string getenv(const char *field);

SPDLOG_API bool fsync(FILE *fp);

SPDLOG_API bool fwrite_bytes(const void *ptr, const size_t n_bytes, FILE *fp);


SPDLOG_API filename_t dir_name(const filename_t &path);

SPDLOG_API bool create_dir(const filename_t &path);

SPDLOG_API bool remove(const filename_t &filename);

SPDLOG_API bool remove_if_exists(const filename_t &filename);

SPDLOG_API bool rename(const filename_t &filename1, const filename_t &filename2) noexcept;

SPDLOG_API bool path_exists(const filename_t &filename) noexcept;

SPDLOG_API std::tuple<filename_t, filename_t> split_by_extension(const filename_t &fname);

SPDLOG_API std::string filename_to_str(const filename_t &filename);

}
}
}
