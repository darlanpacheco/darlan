

#pragma once

#include <cstdio>
#include <cstring>
#include <filesystem>
#include <span>
#include <type_traits>

#include "common/concepts.h"
#include "common/fs/fs_types.h"
#include "common/fs/fs_util.h"

namespace Common::FS {

enum class SeekOrigin {
    SetOrigin,
    CurrentPosition,
    End,
};

template <typename FileStream>
void OpenFileStream(FileStream& file_stream, const std::filesystem::path& path,
                    std::ios_base::openmode open_mode) {
    file_stream.open(path, open_mode);
}


[[nodiscard]] std::string ReadStringFromFile(const std::filesystem::path& path, FileType type);


[[nodiscard]] size_t WriteStringToFile(const std::filesystem::path& path, FileType type,
                                    std::string_view string);


[[nodiscard]] size_t AppendStringToFile(const std::filesystem::path& path, FileType type,
                                        std::string_view string);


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

    [[nodiscard]] std::filesystem::path GetPath() const;

    [[nodiscard]] FileAccessMode GetAccessMode() const;

    [[nodiscard]] FileType GetType() const;

    void Open(const std::filesystem::path& path, FileAccessMode mode,
            FileType type = FileType::BinaryFile,
            FileShareFlag flag = FileShareFlag::ShareReadOnly);

    void Close();

    [[nodiscard]] bool IsOpen() const;

    template <typename T>
    [[nodiscard]] size_t Read(T& data) const {
        if constexpr (IsContiguousContainer<T>) {
            using ContiguousType = typename T::value_type;
            static_assert(std::is_trivially_copyable_v<ContiguousType>, "Data type must be trivially copyable.");
            return ReadSpan<ContiguousType>(data);
        } else {
            return ReadObject(data) ? 1 : 0;
        }
    }

    template <typename T>
    [[nodiscard]] size_t Write(const T& data) const {
        if constexpr (IsContiguousContainer<T>) {
            using ContiguousType = typename T::value_type;
            static_assert(std::is_trivially_copyable_v<ContiguousType>, "Data type must be trivially copyable.");
            return WriteSpan<ContiguousType>(data);
        } else {
            static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");
            return WriteObject(data) ? 1 : 0;
        }
    }

    template <typename T>
        requires std::is_trivially_copyable_v<T>
    [[nodiscard]] size_t ReadSpan(std::span<T> data) const {
        if (IsMappedFile()) {
            std::memcpy(data.data(), mmap_base + mmap_offset, sizeof(T) * data.size());
            return data.size();
        }
        return IsOpen() ? std::fread(data.data(), sizeof(T), data.size(), file) : 0;
    }

    template <typename T>
    [[nodiscard]] size_t WriteSpan(std::span<const T> data) const {
        static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");
        if (IsMappedFile()) {
            std::memcpy(mmap_base + mmap_offset, data.data(), sizeof(T) * data.size());
            return data.size();
        }
        return IsOpen() ? std::fwrite(data.data(), sizeof(T), data.size(), file) : 0;
    }

    template <typename T>
    [[nodiscard]] bool ReadObject(T& object) const {
        static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");
        static_assert(!std::is_pointer_v<T>, "T must not be a pointer to an object.");
        if (IsMappedFile()) {
            std::memcpy(&object, mmap_base + mmap_offset, sizeof(T));
            return sizeof(T);
        }
        return IsOpen() ? std::fread(&object, sizeof(T), 1, file) == 1 : false;
    }

    template <typename T>
    [[nodiscard]] bool WriteObject(const T& object) const {
        static_assert(std::is_trivially_copyable_v<T>, "Data type must be trivially copyable.");
        static_assert(!std::is_pointer_v<T>, "T must not be a pointer to an object.");
        if (IsMappedFile()) {
            std::memcpy(mmap_base + mmap_offset, &object, sizeof(T));
            return sizeof(T);
        }
        return IsOpen() ? std::fwrite(&object, sizeof(T), 1, file) == 1 : false;
    }

    [[nodiscard]] std::string ReadString(size_t length) const;

    [[nodiscard]] size_t WriteString(std::span<const char> string) const;

    bool Flush() const;

    bool Commit() const;

    [[nodiscard]] bool SetSize(u64 size) const;

    [[nodiscard]] u64 GetSize() const;

    [[nodiscard]] bool Seek(s64 offset, SeekOrigin origin = SeekOrigin::SetOrigin) const;

    [[nodiscard]] s64 Tell() const;

    inline bool IsMappedFile() const noexcept { return mmap_fd != -1; }

    std::filesystem::path file_path;
    FileAccessMode file_access_mode{};
    FileType file_type{};
    std::FILE* file = nullptr;
    int mmap_fd = -1;
    u8* mmap_base = nullptr;
    size_t mmap_size = 0;
    mutable s64 mmap_offset = 0;
};

}
