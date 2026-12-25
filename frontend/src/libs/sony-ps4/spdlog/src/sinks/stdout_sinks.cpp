
#include "spdlog_include_spdlog/sinks/stdout_sinks.h"

#include <memory>
#include <mutex>

#include "spdlog_include_spdlog/details/os.h"
#include "spdlog_include_spdlog/pattern_formatter.h"

#ifdef _WIN32
    #include "spdlog/details/windows_include.h"

    #ifndef _USING_V110_SDK71_
        #include <fileapi.h>
    #endif

    #include <io.h>
    #include <stdio.h>
#endif

namespace spdlog {
namespace sinks {

template <typename Mutex>
stdout_sink_base<Mutex>::stdout_sink_base(FILE *file)
    : file_(file) {
#ifdef _WIN32

    handle_ = reinterpret_cast<HANDLE>(::_get_osfhandle(::_fileno(file_)));

    if (handle_ == INVALID_HANDLE_VALUE && file != stdout && file != stderr) {
        throw_spdlog_ex("spdlog::stdout_sink_base: _get_osfhandle() failed", errno);
    }
#endif
}

template <typename Mutex>
void stdout_sink_base<Mutex>::sink_it_(const details::log_msg &msg) {
#ifdef _WIN32
    if (handle_ == INVALID_HANDLE_VALUE) {
        return;
    }

    memory_buf_t formatted;
    base_sink<Mutex>::formatter_->format(msg, formatted);
    auto size = static_cast<DWORD>(formatted.size());
    DWORD bytes_written = 0;
    bool ok = ::WriteFile(handle_, formatted.data(), size, &bytes_written, nullptr) != 0;
    if (!ok) {
        throw_spdlog_ex("stdout_sink_base: WriteFile() failed. GetLastError(): " + std::to_string(::GetLastError()));
    }
#else
    memory_buf_t formatted;
    base_sink<Mutex>::formatter_->format(msg, formatted);
    details::os::fwrite_bytes(formatted.data(), formatted.size(), file_);
#endif
    ::fflush(file_);
}

template <typename Mutex>
void stdout_sink_base<Mutex>::flush_() {
    fflush(file_);
}

template <typename Mutex>
stdout_sink<Mutex>::stdout_sink()
    : stdout_sink_base<Mutex>(stdout) {}

template <typename Mutex>
stderr_sink<Mutex>::stderr_sink()
    : stdout_sink_base<Mutex>(stderr) {}

}
}

#include "spdlog_include_spdlog/details/null_mutex.h"
template class SPDLOG_API spdlog::sinks::stdout_sink<std::mutex>;
template class SPDLOG_API spdlog::sinks::stdout_sink<spdlog::details::null_mutex>;
template class SPDLOG_API spdlog::sinks::stderr_sink<std::mutex>;
template class SPDLOG_API spdlog::sinks::stderr_sink<spdlog::details::null_mutex>;