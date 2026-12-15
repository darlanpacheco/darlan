// The save of the frontend is one .tar of the game's save folders:
// <user id>/savedata/<title id>/... for every user. The frontend keeps the bytes next to the
// other saves and hands them back on the next run. Trophies are not in it.

#include <algorithm>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>

#include "common/logging/log.h"
#include "core/emulator_settings.h"
#include "save_tar.h"

namespace fs = std::filesystem;

namespace {

constexpr size_t Block = 512;

void Octal(char* field, size_t length, u64 value) {
    std::snprintf(field, length, "%0*llo", static_cast<int>(length - 1),
                  static_cast<unsigned long long>(value));
}

void AddHeader(std::vector<u8>& out, const std::string& name, u64 size, bool directory) {
    std::string base = name;
    std::string prefix;
    if (base.size() > 100) {
        const auto slash = base.rfind('/', 155);
        if (slash != std::string::npos && base.size() - slash - 1 <= 100) {
            prefix = base.substr(0, slash);
            base = base.substr(slash + 1);
        }
    }
    char header[Block]{};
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
    std::memcpy(header + 345, prefix.data(), std::min<size_t>(prefix.size(), 155));
    u32 sum = 0;
    for (char c : header) {
        sum += static_cast<u8>(c);
    }
    std::snprintf(header + 148, 8, "%06o", sum);
    header[155] = ' ';
    out.insert(out.end(), header, header + Block);
}

u64 Number(const char* field, size_t length) {
    u64 value = 0;
    for (size_t i = 0; i < length && field[i] >= '0' && field[i] <= '7'; i++) {
        value = value * 8 + static_cast<u64>(field[i] - '0');
    }
    return value;
}

} // namespace

std::vector<u8> Ps4SavePack(const std::string& serial) {
    std::vector<u8> out;
    std::error_code ec;
    const fs::path home = EmulatorSettings.GetHomeDir();
    std::vector<fs::path> users;
    for (const auto& user : fs::directory_iterator(home, ec)) {
        if (user.is_directory() && fs::exists(user.path() / "savedata" / serial, ec)) {
            users.push_back(user.path());
        }
    }
    std::sort(users.begin(), users.end());
    for (const auto& user : users) {
        const fs::path root = user / "savedata" / serial;
        const std::string base = user.filename().string() + "/savedata/" + serial;
        AddHeader(out, base, 0, true);
        std::vector<fs::path> entries;
        for (const auto& entry : fs::recursive_directory_iterator(root, ec)) {
            entries.push_back(entry.path());
        }
        std::sort(entries.begin(), entries.end());
        for (const auto& path : entries) {
            const std::string name = base + "/" + fs::relative(path, root, ec).generic_string();
            if (fs::is_directory(path, ec)) {
                AddHeader(out, name, 0, true);
                continue;
            }
            std::ifstream file(path, std::ios::binary);
            std::vector<u8> data((std::istreambuf_iterator<char>(file)),
                                 std::istreambuf_iterator<char>());
            AddHeader(out, name, data.size(), false);
            out.insert(out.end(), data.begin(), data.end());
            out.resize((out.size() + Block - 1) / Block * Block);
        }
    }
    out.resize(out.size() + 2 * Block);
    return out;
}

void Ps4SaveRestore(const u8* data, size_t size, const std::string& serial) {
    std::error_code ec;
    const fs::path home = EmulatorSettings.GetHomeDir();
    // the saved copy replaces this game's folders
    for (const auto& user : fs::directory_iterator(home, ec)) {
        fs::remove_all(user.path() / "savedata" / serial, ec);
    }
    size_t at = 0;
    while (at + Block <= size) {
        const char* header = reinterpret_cast<const char*>(data + at);
        if (header[0] == 0) {
            break;
        }
        std::string name(header, strnlen(header, 100));
        if (std::memcmp(header + 257, "ustar", 5) == 0 && header[345] != 0) {
            name = std::string(header + 345, strnlen(header + 345, 155)) + "/" + name;
        }
        const u64 length = Number(header + 124, 12);
        const bool directory = header[156] == '5';
        at += Block;
        // only ever write inside the home folder, under savedata/<title id>
        const bool safe = name.find("..") == std::string::npos && name.find("/savedata/" + serial) !=
                                                                         std::string::npos;
        if (safe && at + length <= size) {
            const fs::path target = home / name;
            if (directory) {
                fs::create_directories(target, ec);
            } else {
                fs::create_directories(target.parent_path(), ec);
                std::ofstream file(target, std::ios::binary | std::ios::trunc);
                file.write(reinterpret_cast<const char*>(data + at), static_cast<std::streamsize>(length));
            }
        }
        at += (length + Block - 1) / Block * Block;
    }
}
