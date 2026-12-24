#include "xenia_core/save.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <system_error>

namespace fs = std::filesystem;

namespace {

constexpr size_t kBlock = 512;
constexpr const char* kSavedGame = "00000001";
constexpr const char* kProfileTitle = "FFFE07D1";
constexpr const char* kProfileType = "00010000";

void Octal(char* field, size_t length, uint64_t value) {
  std::snprintf(field, length, "%0*llo", static_cast<int>(length - 1),
                static_cast<unsigned long long>(value));
}

void AddHeader(std::vector<uint8_t>& out, const std::string& name,
               uint64_t size, bool directory) {
  std::string base = name;
  std::string prefix;
  if (base.size() > 100) {
    const auto slash = base.rfind('/', 155);
    if (slash != std::string::npos && base.size() - slash - 1 <= 100) {
      prefix = base.substr(0, slash);
      base = base.substr(slash + 1);
    }
  }
  char header[kBlock]{};
  std::memcpy(header, base.data(), std::min<size_t>(base.size(), 100));
  Octal(header + 100, 8, directory ? 0755 : 0644);
  Octal(header + 108, 8, 0);
  Octal(header + 116, 8, 0);
  Octal(header + 124, 12, directory ? 0 : size);
  Octal(header + 136, 12, 0);
  std::memset(header + 148, ' ', 8);
  header[156] = directory ? '5' : '0';
  std::memcpy(header + 257, "ustar", 6);
  std::memcpy(header + 263, "00", 2);
  std::memcpy(header + 345, prefix.data(),
              std::min<size_t>(prefix.size(), 155));
  uint32_t sum = 0;
  for (char c : header) {
    sum += static_cast<uint8_t>(c);
  }
  std::snprintf(header + 148, 8, "%06o", sum);
  header[155] = ' ';
  out.insert(out.end(), header, header + kBlock);
}

uint64_t Number(const char* field, size_t length) {
  uint64_t value = 0;
  for (size_t i = 0; i < length && field[i] >= '0' && field[i] <= '7'; i++) {
    value = value * 8 + static_cast<uint64_t>(field[i] - '0');
  }
  return value;
}

void AddFile(std::vector<uint8_t>& out, const fs::path& content,
             const fs::path& path) {
  std::ifstream file(path, std::ios::binary);
  if (!file) {
    return;
  }
  std::vector<uint8_t> data((std::istreambuf_iterator<char>(file)),
                            std::istreambuf_iterator<char>());
  AddHeader(out, path.lexically_relative(content).generic_string(), data.size(),
            false);
  out.insert(out.end(), data.begin(), data.end());
  out.resize((out.size() + kBlock - 1) / kBlock * kBlock);
}

bool AddFolder(std::vector<uint8_t>& out, const fs::path& content,
               const fs::path& root) {
  std::error_code ec;
  if (!fs::is_directory(root, ec)) {
    return false;
  }
  std::vector<fs::path> entries;
  for (const auto& entry : fs::recursive_directory_iterator(root, ec)) {
    entries.push_back(entry.path());
  }
  if (entries.empty()) {
    return false;
  }
  std::sort(entries.begin(), entries.end());
  AddHeader(out, root.lexically_relative(content).generic_string(), 0, true);
  for (const auto& path : entries) {
    if (fs::is_directory(path, ec)) {
      AddHeader(out, path.lexically_relative(content).generic_string(), 0, true);
    } else {
      AddFile(out, content, path);
    }
  }
  return true;
}

struct Entry {
  std::string name;
  bool directory;
  const uint8_t* data;
  size_t size;
};

std::vector<Entry> ReadEntries(const uint8_t* data, size_t size) {
  std::vector<Entry> entries;
  size_t at = 0;
  while (at + kBlock <= size) {
    const char* header = reinterpret_cast<const char*>(data + at);
    if (header[0] == 0) {
      break;
    }
    std::string name(header, strnlen(header, 100));
    if (std::memcmp(header + 257, "ustar", 5) == 0 && header[345] != 0) {
      name = std::string(header + 345, strnlen(header + 345, 155)) + "/" + name;
    }
    const uint64_t length = Number(header + 124, 12);
    const bool directory = header[156] == '5';
    at += kBlock;
    const bool safe = fs::path(name).is_relative() &&
                      name.find("..") == std::string::npos;
    if (safe && length <= size - at) {
      entries.push_back({name, directory, data + at,
                         static_cast<size_t>(length)});
    }
    at += (length + kBlock - 1) / kBlock * kBlock;
  }
  return entries;
}

}  // namespace

std::vector<uint8_t> XeniaSavePack(const fs::path& content, uint32_t title_id) {
  std::vector<uint8_t> out;
  std::error_code ec;
  char title[9];
  std::snprintf(title, sizeof(title), "%08X", title_id);

  std::vector<fs::path> users;
  for (const auto& user : fs::directory_iterator(content, ec)) {
    if (user.is_directory(ec)) {
      users.push_back(user.path());
    }
  }
  std::sort(users.begin(), users.end());

  for (const auto& user : users) {
    const size_t before = out.size();
    bool found = AddFolder(out, content, user / title / kSavedGame);
    found = AddFolder(out, content, user / title / "Headers" / kSavedGame) ||
            found;
    const fs::path profile =
        user / kProfileTitle / kProfileType / user.filename();
    const fs::path settings = profile / (std::string(title) + ".gpd");
    if (fs::exists(settings, ec)) {
      AddFile(out, content, settings);
    }
    if (found || out.size() != before) {
      AddFile(out, content, profile / "Account");
    }
  }
  if (!out.empty()) {
    out.resize(out.size() + 2 * kBlock);
  }
  return out;
}

void XeniaSaveRestore(const fs::path& content, const uint8_t* data,
                      size_t size) {
  std::error_code ec;
  std::vector<Entry> entries = ReadEntries(data, size);
  for (const Entry& entry : entries) {
    const fs::path target = content / entry.name;
    if (entry.directory && target.filename() == kSavedGame &&
        fs::is_directory(target, ec) && !fs::is_empty(target, ec)) {
      return;
    }
  }
  for (const Entry& entry : entries) {
    const fs::path target = content / entry.name;
    if (entry.directory) {
      fs::create_directories(target, ec);
    } else if (!fs::exists(target, ec)) {
      fs::create_directories(target.parent_path(), ec);
      std::ofstream file(target, std::ios::binary);
      file.write(reinterpret_cast<const char*>(entry.data),
                 static_cast<std::streamsize>(entry.size));
    }
  }
}
