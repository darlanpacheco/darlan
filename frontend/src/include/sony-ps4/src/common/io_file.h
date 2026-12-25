
#pragma once

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <optional>
#include <span>
#include <type_traits>

#include "common/assert.h"
#include "common/concepts.h"
#include "common/types.h"
#include "enum.h"

namespace Common::FS {

enum class FileAccessMode {
    Read = 1 << 0,
    Write = 1 << 1,
    ReadWrite = Read | Write,
    Append = 1 << 2,
    ReadAppend = Read | Append,
    Create = 1 << 3,
};
DECLARE_ENUM_FLAG_OPERATORS(FileAccessMode);

enum class FileType {
    BinaryFile,
    TextFile,
};

enum class FileShareFlag {
    ShareNone,
    ShareReadOnly,
    ShareWriteOnly,
    ShareReadWrite,
};

enum class SeekOrigin : u32 {
    SetOrigin,
    CurrentPosition,
    End,
};

struct FileIdentity {
    u64 device{};
    u64 file_hi{};
    u64 file_lo{};

    bool operator==(const FileIdentity&) const = default;
};

struct FileInfo {
    FileIdentity identity{};
    u64 size{};
    s64 mtime_sec{};
    s64 mtime_nsec{};
    s64 atime_sec{};
    s64 atime_nsec{};
    s64 ctime_sec{};
    s64 ctime_nsec{};
    bool is_directory{};
};

[[nodiscard]] std::optional<FileInfo> GetFileInfo(const std::filesystem::path& path);

class IOFile final {
public:
    IOFile();

    explicit IOFile(const std::string& path, FileAccessMode mode,
                    FileType type = FileType::BinaryFile,
                    FileShareFlag flag = FileShareFlag::ShareReadOnly);

    explicit IOFile(std::string_view path, FileAccessMode mode,
                    FileType type = FileType::BinaryFile,
                    FileShareFlag flag = FileShareFlag::ShareReadOnly);
    explicit IOFile(const std::filesystem::path& path, FileAccessMode mode,
                    FileType type = FileType::BinaryFile,
                    FileShareFlag flag = FileShareFlag::ShareReadOnly);

    ~IOFile();

    IOFile(const IOFile&) = delete;
    IOFile& operator=(const IOFile&) = delete;

    IOFile(IOFile&& other) noexcept;
    IOFile& operator=(IOFile&& other) noexcept;

    std::filesystem::path GetPath() const {
        return file_path;
    }

    FileAccessMode GetAccessMode() const {
        return file_access_mode;
    }

    FileType GetType() const {
        return file_type;
    }

    bool IsOpen() const {
        return file != nullptr;
    }

    bool IsWriteOnly() const {
        return file_access_mode == FileAccessMode::Append ||
               file_access_mode == FileAccessMode::Write;
    }

    uintptr_t GetFileMapping();

    int Open(const std::filesystem::path& path, FileAccessMode mode,
             FileType type = FileType::BinaryFile,
             FileShareFlag flag = FileShareFlag::ShareReadOnly);
    void Close();

    void Unlink();

    bool Flush() const;
    bool Commit() const;

    bool SetSize(u64 size) const;
    u64 GetSize() const;
    [[nodiscard]] std::optional<FileInfo> GetInfo() const;

    bool Seek(s64 offset, SeekOrigin origin = SeekOrigin::SetOrigin) const;
    s64 Tell() const;

    template <typename T>
    size_t Read(T& data) const {
        if constexpr (IsContiguousContainer<T>) {
            using ContiguousType = typename T::value_type;
            static_assert(std::is_trivially_copyable_v<ContiguousType>,
                          "Data type must be trivially copyable.");
            return ReadSpan<ContiguousType>(data);
        } else {
            return ReadObject(data) ? 1 : 0;
        }
    }

    template <typename T>
    size_t Write(const T& data) const {
        if constexpr (IsContiguousContainer<T>) {
            using ContiguousType = typename T::value_type;
            static_assert(std::is_trivially_copyable_v<ContiguousType>,
                          "Data type must be trivially copyable.");
            return WriteSpan<ContiguousType>(data);
        } else {
            static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");
            return WriteObject(data) ? 1 : 0;
        }
    }

    template <typename T>
    size_t ReadSpan(std::span<T> data) const {
        static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");

        if (!IsOpen()) {
            return 0;
        }

        return ReadRaw<T>(data.data(), data.size());
    }

    template <typename T>
    size_t ReadRaw(void* data, size_t size) const {
        u64 read = std::fread(data, sizeof(T), size, file);
        ASSERT_MSG(std::ferror(file) == 0, "Failed to read file, error = {}", std::strerror(errno));
        return read;
    }

    template <typename T>
    size_t WriteSpan(std::span<const T> data) const {
        static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");

        if (!IsOpen()) {
            return 0;
        }

        u64 written = std::fwrite(data.data(), sizeof(T), data.size(), file);
        ASSERT_MSG(std::ferror(file) == 0, "Failed to write to file, error = {}",
                   std::strerror(errno));
        std::fflush(file);
        return written;
    }

    template <typename T>
    bool ReadObject(T& object) const {
        static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");
        static_assert(!std::is_pointer_v<T>, "T must not be a pointer to an object.");

        if (!IsOpen()) {
            return false;
        }

        bool success = std::fread(&object, sizeof(T), 1, file) == 1;
        ASSERT_MSG(std::ferror(file) == 0, "Failed to read file, error = {}", std::strerror(errno));
        return success;
    }

    template <typename T>
    size_t WriteRaw(const void* data, size_t size) const {
        u64 bytes = std::fwrite(data, sizeof(T), size, file);
        ASSERT_MSG(std::ferror(file) == 0, "Failed to write to file, error = {}",
                   std::strerror(errno));
        std::fflush(file);
        return bytes;
    }

    template <typename T>
    bool WriteObject(const T& object) const {
        static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");
        static_assert(!std::is_pointer_v<T>, "T must not be a pointer to an object.");

        if (!IsOpen()) {
            return false;
        }

        u64 bytes = std::fwrite(&object, sizeof(T), 1, file) == 1;
        ASSERT_MSG(std::ferror(file) == 0, "Failed to read file, error = {}", std::strerror(errno));
        std::fflush(file);
        return bytes;
    }

    std::string ReadString(size_t length) const;

    size_t WriteString(std::span<const char> string) const {
        return WriteSpan(string);
    }

    static size_t WriteBytes(const std::filesystem::path path, const auto& data) {
        IOFile out(path, FileAccessMode::Create);
        return out.Write(data);
    }
    std::FILE* file = nullptr;

private:
    std::filesystem::path file_path;
    FileAccessMode file_access_mode{};
    FileType file_type{};

    uintptr_t file_mapping = 0;
};

u64 GetDirectorySize(const std::filesystem::path& path);

}
