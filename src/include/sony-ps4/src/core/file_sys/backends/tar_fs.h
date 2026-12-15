#pragma once

#include <map>
#include <string>
#include <unordered_map>
#include <vector>

#include "core/file_sys/ifile.h"

namespace Core::FileSys {

/// The game as the frontend hands it over: a read-only .tar mapped in memory, never a path.
constexpr const char* MemoryGameName = "memory:game.tar";

void SetMemoryGame(const u8* data, u64 size);
const u8* MemoryGameData();
u64 MemoryGameSize();

class TarBackend final : public IBackend {
public:
    TarBackend(const u8* data, u64 size);

    bool Exists(std::string_view rel_path) override;
    bool IsDirectory(std::string_view rel_path) override;
    bool Stat(std::string_view rel_path, FileStat& out) override;

    std::unique_ptr<IFile> Open(std::string_view rel_path,
                                Common::FS::FileAccessMode mode) override;
    std::unique_ptr<IDirectory> OpenDir(std::string_view rel_path) override;

    bool IsReadOnly() const override {
        return true;
    }

    std::filesystem::path RootPath() const override {
        return MemoryGameName;
    }

    std::optional<std::vector<u8>> ReadFile(std::string_view rel_path) const override;

    struct Entry {
        u64 offset{0};
        u64 size{0};
        s64 mtime{0};
        u32 inode{0};
        bool is_directory{false};
    };

private:
    const Entry* Find(std::string_view rel_path) const;
    void Add(const std::string& path, const Entry& entry);

    const u8* m_data;
    std::unordered_map<std::string, Entry> m_entries;
    std::unordered_map<std::string, std::vector<std::string>> m_children;
};

} // namespace Core::FileSys
