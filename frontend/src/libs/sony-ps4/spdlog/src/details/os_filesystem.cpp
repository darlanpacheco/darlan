
#include <filesystem>
#include <string>

#include "spdlog_include_spdlog/common.h"
#include "spdlog_include_spdlog/details/os.h"

namespace spdlog {
namespace details {
namespace os {

bool remove(const filename_t &filename) { return std::filesystem::remove(filename); }

bool remove_if_exists(const filename_t &filename) {
    if (path_exists(filename)) {
        return os::remove(filename);
    }
    return false;
}

bool rename(const filename_t &filename1, const filename_t &filename2) noexcept {
    if (!std::filesystem::is_regular_file(filename1)) {
        return false;
    }
    std::error_code ec;
    std::filesystem::rename(filename1, filename2, ec);
    return !ec;
}

bool path_exists(const filename_t &filename) noexcept { return std::filesystem::exists(filename); }

filename_t dir_name(const filename_t &path) { return path.parent_path(); }

bool create_dir(const filename_t &path) {
    std::error_code ec;
    return std::filesystem::create_directories(path, ec) || !ec;
}

std::tuple<filename_t, filename_t> split_by_extension(const filename_t &fname) {
    const auto ext = fname.extension();
    auto without_ext = filename_t(fname).replace_extension();
    return std::make_tuple(without_ext, ext);
}
}
}
}
