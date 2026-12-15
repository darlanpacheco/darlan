#include <algorithm>
#include <cstring>

#include "core/file_sys/backends/tar_fs.h"
#include "core/kernel/kernel.h"

namespace Core::FileSys {

namespace {

const u8* g_game_data = nullptr;
u64 g_game_size = 0;

constexpr u64 BlockSize = 512;

u64 ParseNumber(const char* field, size_t length) {
    if (static_cast<u8>(field[0]) & 0x80) {
        u64 value = static_cast<u8>(field[0]) & 0x7f;
        for (size_t i = 1; i < length; i++) {
            value = (value << 8) | static_cast<u8>(field[i]);
        }
        return value;
    }
    u64 value = 0;
    for (size_t i = 0; i < length && field[i] >= '0' && field[i] <= '7'; i++) {
        value = value * 8 + static_cast<u64>(field[i] - '0');
    }
    return value;
}

std::string FieldString(const char* field, size_t length) {
    return std::string(field, strnlen(field, length));
}

std::string Normalize(std::string_view path) {
    while (path.starts_with("./") || path.starts_with("/")) {
        path.remove_prefix(path.starts_with("./") ? 2 : 1);
    }
    while (path.ends_with("/")) {
        path.remove_suffix(1);
    }
    return std::string(path);
}

// "<length> <key>=<value>\n" records of a pax header
void ParsePax(const char* data, u64 size, std::string& path, u64& file_size, bool& has_size) {
    u64 position = 0;
    while (position < size) {
        u64 length = 0;
        u64 digits = 0;
        while (position + digits < size && data[position + digits] >= '0' &&
               data[position + digits] <= '9') {
            length = length * 10 + static_cast<u64>(data[position + digits] - '0');
            digits++;
        }
        if (length == 0 || position + length > size || position + digits + 1 >= size) {
            break;
        }
        const std::string_view record(data + position + digits + 1, length - digits - 2);
        if (record.starts_with("path=")) {
            path = std::string(record.substr(5));
        } else if (record.starts_with("size=")) {
            file_size = std::stoull(std::string(record.substr(5)));
            has_size = true;
        }
        position += length;
    }
}

class TarFile final : public IFile {
public:
    TarFile(const u8* data, TarBackend::Entry entry) : m_data(data), m_entry(entry) {}

    s64 Read(void* dst, u64 size) override {
        if (m_position >= m_entry.size) {
            return 0;
        }
        const u64 count = std::min(size, m_entry.size - m_position);
        std::memcpy(dst, m_data + m_entry.offset + m_position, count);
        m_position += count;
        return static_cast<s64>(count);
    }

    s64 Write(const void*, u64) override {
        return -1;
    }

    bool Seek(s64 offset, Common::FS::SeekOrigin origin) override {
        s64 base = 0;
        if (origin == Common::FS::SeekOrigin::CurrentPosition) {
            base = static_cast<s64>(m_position);
        } else if (origin == Common::FS::SeekOrigin::End) {
            base = static_cast<s64>(m_entry.size);
        }
        if (base + offset < 0) {
            return false;
        }
        m_position = static_cast<u64>(base + offset);
        return true;
    }

    u64 Tell() const override {
        return m_position;
    }

    u64 Size() const override {
        return m_entry.size;
    }

    bool Flush() override {
        return true;
    }

    bool IsOpen() const override {
        return true;
    }

    void Stat(FileStat& out) override {
        out = {};
        out.size = m_entry.size;
        out.inode = m_entry.inode;
        out.mtime_sec = out.atime_sec = out.ctime_sec = m_entry.mtime;
    }

    bool IsReadOnly() const override {
        return true;
    }

    MmapPolicy GetMmapPolicy() const override {
        return MmapPolicy::Copy;
    }

    // The game is already in memory: copy the range into fresh pages and set the protection
    bool Map(VAddr addr, u64 size, u64 offset, MemoryMapFlags, MemoryProt raw_prot) override {
        const auto& memory = Core::Memory::Instance();
        auto& address_space = memory->GetAddressSpace();
        address_space.Map(addr, size);

        auto* dst = std::bit_cast<u8*>(addr);
        const u64 available = offset < m_entry.size ? m_entry.size - offset : 0;
        const u64 count = std::min(size, available);
        if (count > 0) {
            std::memcpy(dst, m_data + m_entry.offset + offset, count);
        }
        if (count < size) {
            std::memset(dst + count, 0, size - count);
        }

        Core::MemoryPermission perms{};
        if (True(raw_prot & MemoryProt::CpuRead)) {
            perms |= Core::MemoryPermission::Read;
        }
        if (True(raw_prot & MemoryProt::CpuWrite)) {
            perms |= Core::MemoryPermission::Write;
        }
        if (True(raw_prot & MemoryProt::CpuExec)) {
            perms |= Core::MemoryPermission::Execute;
        }
        address_space.Protect(addr, size, perms);
        return true;
    }

private:
    const u8* m_data;
    TarBackend::Entry m_entry;
    u64 m_position{0};
};

class TarDirectory final : public IDirectory {
public:
    TarDirectory(std::vector<DirEntry> entries) : m_entries(std::move(entries)) {}

    bool Next(DirEntry& out) override {
        if (m_index >= m_entries.size()) {
            return false;
        }
        out = m_entries[m_index++];
        return true;
    }

    void Rewind() override {
        m_index = 0;
    }

private:
    std::vector<DirEntry> m_entries;
    size_t m_index{0};
};

} // namespace

void SetMemoryGame(const u8* data, u64 size) {
    g_game_data = data;
    g_game_size = size;
}

const u8* MemoryGameData() {
    return g_game_data;
}

u64 MemoryGameSize() {
    return g_game_size;
}

TarBackend::TarBackend(const u8* data, u64 size) : m_data(data) {
    m_entries[""] = Entry{.is_directory = true, .inode = 1};
    u32 next_inode = 2;
    u64 position = 0;
    std::string long_name;
    std::string pax_path;
    u64 pax_size = 0;
    bool pax_has_size = false;

    while (position + BlockSize <= size) {
        const char* header = reinterpret_cast<const char*>(data + position);
        if (std::all_of(header, header + BlockSize, [](char c) { return c == 0; })) {
            break;
        }
        u64 file_size = ParseNumber(header + 124, 12);
        const char type = header[156];
        const u64 body = position + BlockSize;
        u64 data_size = file_size;
        if (body + file_size > size) {
            break;
        }

        if (type == 'x') {
            ParsePax(reinterpret_cast<const char*>(data + body), file_size, pax_path, pax_size,
                     pax_has_size);
        } else if (type == 'L') {
            long_name = FieldString(reinterpret_cast<const char*>(data + body), file_size);
        } else if (type == 'g') {
        } else {
            std::string name = FieldString(header, 100);
            if (std::memcmp(header + 257, "ustar", 5) == 0) {
                const std::string prefix = FieldString(header + 345, 155);
                if (!prefix.empty()) {
                    name = prefix + "/" + name;
                }
            }
            if (!long_name.empty()) {
                name = long_name;
            }
            if (!pax_path.empty()) {
                name = pax_path;
            }
            if (pax_has_size) {
                file_size = pax_size;
                data_size = pax_size;
            }
            const bool is_directory = type == '5' || (!name.empty() && name.back() == '/');
            if (type == '0' || type == '\0' || type == '7' || is_directory) {
                Add(Normalize(name),
                    Entry{.offset = body,
                          .size = is_directory ? 0 : file_size,
                          .mtime = static_cast<s64>(ParseNumber(header + 136, 12)),
                          .inode = next_inode++,
                          .is_directory = is_directory});
            }
            long_name.clear();
            pax_path.clear();
            pax_has_size = false;
        }
        position = body + (data_size + BlockSize - 1) / BlockSize * BlockSize;
    }
}

void TarBackend::Add(const std::string& path, const Entry& entry) {
    if (path.empty()) {
        return;
    }
    // Directories the archive does not list are made from the paths of the files
    std::string parent;
    size_t start = 0;
    while (true) {
        const size_t slash = path.find('/', start);
        if (slash == std::string::npos) {
            break;
        }
        const std::string directory = path.substr(0, slash);
        if (!m_entries.contains(directory)) {
            m_entries[directory] = Entry{.inode = static_cast<u32>(m_entries.size() + 1000000),
                                         .is_directory = true};
            m_children[parent].push_back(directory);
        }
        parent = directory;
        start = slash + 1;
    }
    const auto [it, inserted] = m_entries.try_emplace(path, entry);
    if (inserted) {
        m_children[parent].push_back(path);
    } else {
        it->second = entry;
    }
}

const TarBackend::Entry* TarBackend::Find(std::string_view rel_path) const {
    const auto it = m_entries.find(Normalize(rel_path));
    return it == m_entries.end() ? nullptr : &it->second;
}

bool TarBackend::Exists(std::string_view rel_path) {
    return Find(rel_path) != nullptr;
}

bool TarBackend::IsDirectory(std::string_view rel_path) {
    const auto* entry = Find(rel_path);
    return entry && entry->is_directory;
}

bool TarBackend::Stat(std::string_view rel_path, FileStat& out) {
    const auto* entry = Find(rel_path);
    if (!entry) {
        return false;
    }
    out = {};
    out.size = entry->size;
    out.inode = entry->inode;
    out.mtime_sec = out.atime_sec = out.ctime_sec = entry->mtime;
    out.is_directory = entry->is_directory;
    return true;
}

std::unique_ptr<IFile> TarBackend::Open(std::string_view rel_path,
                                        Common::FS::FileAccessMode mode) {
    const auto* entry = Find(rel_path);
    if (!entry || entry->is_directory || mode != Common::FS::FileAccessMode::Read) {
        return nullptr;
    }
    return std::make_unique<TarFile>(m_data, *entry);
}

std::unique_ptr<IDirectory> TarBackend::OpenDir(std::string_view rel_path) {
    const std::string path = Normalize(rel_path);
    const auto* entry = Find(path);
    if (!entry || !entry->is_directory) {
        return nullptr;
    }
    std::vector<DirEntry> entries;
    if (const auto children = m_children.find(path); children != m_children.end()) {
        for (const auto& child : children->second) {
            const auto& child_entry = m_entries.at(child);
            entries.push_back(DirEntry{.name = child.substr(child.rfind('/') + 1),
                                       .is_directory = child_entry.is_directory,
                                       .size = child_entry.size});
        }
    }
    return std::make_unique<TarDirectory>(std::move(entries));
}

std::optional<std::vector<u8>> TarBackend::ReadFile(std::string_view rel_path) const {
    const auto* entry = Find(rel_path);
    if (!entry || entry->is_directory) {
        return std::nullopt;
    }
    return std::vector<u8>(m_data + entry->offset, m_data + entry->offset + entry->size);
}

} // namespace Core::FileSys
