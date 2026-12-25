
#pragma once

#include <filesystem>
namespace Common::FS {

bool CreateSymlink(std::filesystem::path from, std::filesystem::path to);
bool IsSymlink(const std::filesystem::path &path);

}
