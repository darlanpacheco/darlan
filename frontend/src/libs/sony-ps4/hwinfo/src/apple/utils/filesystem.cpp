#include "hwinfo_include_hwinfo/platform.h"

#ifdef HWINFO_APPLE

#include <string>
#include <vector>

#include "hwinfo_include_hwinfo/utils/filesystem.h"

bool hwinfo::filesystem::exists(const std::string& path) {
  return false;
}

std::vector<std::string> hwinfo::filesystem::getDirectoryEntries(const std::string& path) {
  return {};
}

int64_t hwinfo::filesystem::get_specs_by_file_path(const std::string& path) { return -1; }

#endif
