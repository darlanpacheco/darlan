// SPDX-FileCopyrightText: Copyright 2026 Eden Emulator Project
// SPDX-License-Identifier: GPL-3.0-or-later

// SPDX-FileCopyrightText: Copyright 2021 yuzu Emulator Project
// SPDX-License-Identifier: GPL-2.0-or-later

#include <vector>

#include "common/assert.h"
#include "common/bit_util.h"
#include "common/fs/file.h"
#include "common/fs/fs.h"
#include "common/fs/fs_types.h"
#include "common/logging.h"
#include "common/literals.h"

#include <unistd.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>


namespace Common::FS {

namespace fs = std::filesystem;

namespace {


/**
* Converts the file access mode and file type enums to a file access mode string.
*
* @param mode File access mode
* @param type File type
*
* @returns A pointer to a string representing the file access mode.
*/
[[nodiscard]] constexpr const char* AccessModeToStr(FileAccessMode mode, FileType type) {
    switch (type) {
    case FileType::BinaryFile:
        switch (mode) {
        case FileAccessMode::Read:
            return "rb";
        case FileAccessMode::Write:
            return "wb";
        case FileAccessMode::Append:
            return "ab";
        case FileAccessMode::ReadWrite:
            return "r+b";
        case FileAccessMode::ReadAppend:
            return "a+b";
        }
        break;
    case FileType::TextFile:
        switch (mode) {
        case FileAccessMode::Read:
            return "r";
        case FileAccessMode::Write:
            return "w";
        case FileAccessMode::Append:
            return "a";
        case FileAccessMode::ReadWrite:
            return "r+";
        case FileAccessMode::ReadAppend:
            return "a+";
        }
        break;
    }

    return "";
}


/**
* Converts the seek origin enum to a seek origin integer.
*
* @param origin Seek origin
*
* @returns Seek origin integer.
*/
[[nodiscard]] constexpr int ToSeekOrigin(SeekOrigin origin) {
    switch (origin) {
    case SeekOrigin::SetOrigin:
    default:
        return SEEK_SET;
    case SeekOrigin::CurrentPosition:
        return SEEK_CUR;
    case SeekOrigin::End:
        return SEEK_END;
    }
}

} // Anonymous namespace

std::string ReadStringFromFile(const std::filesystem::path& path, FileType type) {
    if (!IsFile(path)) {
        return "";
    }

    IOFile io_file{path, FileAccessMode::Read, type};

    return io_file.ReadString(io_file.GetSize());
}

size_t WriteStringToFile(const std::filesystem::path& path, FileType type,
                        std::string_view string) {
    if (Exists(path) && !IsFile(path)) {
        return 0;
    }

    IOFile io_file{path, FileAccessMode::Write, type};

    return io_file.WriteString(string);
}

size_t AppendStringToFile(const std::filesystem::path& path, FileType type,
                        std::string_view string) {
    if (Exists(path) && !IsFile(path)) {
        return 0;
    }

    IOFile io_file{path, FileAccessMode::Append, type};

    return io_file.WriteString(string);
}

IOFile::IOFile() = default;

IOFile::IOFile(const std::string& path, FileAccessMode mode, FileType type, FileShareFlag flag) {
    Open(path, mode, type, flag);
}

IOFile::IOFile(std::string_view path, FileAccessMode mode, FileType type, FileShareFlag flag) {
    Open(path, mode, type, flag);
}

IOFile::IOFile(const fs::path& path, FileAccessMode mode, FileType type, FileShareFlag flag) {
    Open(path, mode, type, flag);
}

IOFile::~IOFile() {
    Close();
}

IOFile::IOFile(IOFile&& other) noexcept {
    std::swap(file_path, other.file_path);
    std::swap(file_access_mode, other.file_access_mode);
    std::swap(file_type, other.file_type);
    std::swap(file, other.file);
}

IOFile& IOFile::operator=(IOFile&& other) noexcept {
    std::swap(file_path, other.file_path);
    std::swap(file_access_mode, other.file_access_mode);
    std::swap(file_type, other.file_type);
    std::swap(file, other.file);
    return *this;
}

fs::path IOFile::GetPath() const {
    return file_path;
}

FileAccessMode IOFile::GetAccessMode() const {
    return file_access_mode;
}

FileType IOFile::GetType() const {
    return file_type;
}

static int PlatformMapReadOnly(IOFile& io, const char* path) {
    io.mmap_fd = open(path, O_RDONLY);
    if (io.mmap_fd > 0) {
        struct stat st;
        fstat(io.mmap_fd, &st);
        io.mmap_size = st.st_size;

        int map_flags = MAP_PRIVATE;
#ifdef MAP_PREFAULT_READ
        // Prefaults reads so the final resulting pagetable from this big stupid mmap()
        // isn't comically lazily loaded, we just coalesce everything in-place for our
        // lovely mmap flags; if we didn't prefault the reads the page table will be
        // constructed in-place (i.e on a read-by-read basis) causing lovely soft-faults
        // which would nuke any performance gains.
        //
        // This of course incurs a cost in the initial mmap(2) call, but that is fine.
        map_flags |= MAP_PREFAULT_READ;
#endif
#ifdef MAP_NOSYNC
        // This causes physical media to not be synched to our file/memory
        // This means that if the read-only file is written to, we won't see changes
        // or we may see changes which are just funnily scattered, in any case
        // this presumes the files won't be changed during execution
        //
        // Do not ever use this on write files (if we ever support that); this will create
        // a fun amount of fragmentation on the disk.
        map_flags |= MAP_NOSYNC;
#endif
#if defined(NDEBUG) && defined(MAP_NOCORE)
        map_flags |= MAP_NOCORE;
#endif
#ifdef MAP_HUGE_2MB
        map_flags |= MAP_HUGE_2MB; //2mb pages
#elif defined(MAP_ALIGNED)
        // File must be big enough that it's worth to super align. We can't just super-align every
        // file otherwise we will run out of alignments for actually important files :)
        // System doesn't guarantee a super alignment, but if it's available it will delete
        // about 3 layers(?) of the TLB tree for each read/write.
        // Again the cost of faults may make this negligible gains, but hey, we gotta work
        // what we gotta work with.
        map_flags |= MAP_ALIGNED(21); //2^21 = 2mb use 2MB pages
#endif
        io.mmap_base = (u8*)mmap(nullptr, io.mmap_size, PROT_READ, map_flags, io.mmap_fd, 0);
        if (io.mmap_base == MAP_FAILED) {
            close(io.mmap_fd);
            io.mmap_fd = -1;
        } else {
            using namespace Common::Literals;
            // For small files it is acceptable to use a full readahead
            // See https://github.com/torvalds/linux/blob/e80d033851b3bc94c3d254ac66660ddd0a49d72c/include/linux/pagemap.h#L1392
            if (u64(st.st_size) >= 256_MiB) {
                posix_madvise(io.mmap_base, io.mmap_size, POSIX_MADV_RANDOM);
            } else {
                posix_madvise(io.mmap_base, io.mmap_size, POSIX_MADV_SEQUENTIAL);
            }
        }
    }
    return io.mmap_fd;
}
static void PlatformUnmap(IOFile& io) {
    if (io.mmap_fd != -1) {
        munmap(io.mmap_base, io.mmap_size);
        close(io.mmap_fd);
        io.mmap_fd = -1;
    }
}

void IOFile::Open(const fs::path& path, FileAccessMode mode, FileType type, FileShareFlag flag) {
    Close();
    file_path = path;
    file_access_mode = mode;
    file_type = type;
    errno = 0;
    if (type == FileType::BinaryFile && mode == FileAccessMode::Read) {
        if (PlatformMapReadOnly(*this, path.c_str()) == -1) {
            LOG_ERROR(Common_Filesystem, "Error mmap'ing file: {}", path.c_str());
        }
    }
    if (mmap_fd == -1) {
        file = std::fopen(path.c_str(), AccessModeToStr(mode, type)); // mmap(2) failed or simply we can't use it
    }
    if (!IsOpen()) {
        const auto ec = std::error_code{errno, std::generic_category()};
        LOG_ERROR(Common_Filesystem, "Failed to open the file at path={}, ec_message={}",
            PathToUTF8String(file_path), ec.message());
    }
}

void IOFile::Close() {
    PlatformUnmap(*this);
    if (file) {
        errno = 0;
        const auto close_result = std::fclose(file) == 0;
        if (!close_result) {
            const auto ec = std::error_code{errno, std::generic_category()};
            LOG_ERROR(Common_Filesystem, "Failed to close the file at path={}, ec_message={}",
                PathToUTF8String(file_path), ec.message());
        }
        file = nullptr;
    }
}

bool IOFile::IsOpen() const {
    return file != nullptr || IsMappedFile();
}

std::string IOFile::ReadString(size_t length) const {
    std::vector<char> string_buffer(length);

    const auto chars_read = ReadSpan<char>(string_buffer);
    const auto string_size = chars_read != length ? chars_read : length;

    return std::string{string_buffer.data(), string_size};
}

size_t IOFile::WriteString(std::span<const char> string) const {
    return WriteSpan(string);
}

bool IOFile::Flush() const {
    ASSERT(!IsMappedFile());
    if (file) {
        errno = 0;
        auto const flush_result = std::fflush(file) == 0;
        if (!flush_result) {
            const auto ec = std::error_code{errno, std::generic_category()};
            LOG_ERROR(Common_Filesystem, "Failed to flush the file at path={}, ec_message={}",
                PathToUTF8String(file_path), ec.message());
        }
        return flush_result;
    }
    return false;
}

bool IOFile::Commit() const {
    ASSERT(!IsMappedFile());
    if (file) {
        errno = 0;
        const auto commit_result = std::fflush(file) == 0 && fsync(fileno(file)) == 0;
        if (!commit_result) {
            const auto ec = std::error_code{errno, std::generic_category()};
            LOG_ERROR(Common_Filesystem, "Failed to commit the file at path={}, ec_message={}",
                PathToUTF8String(file_path), ec.message());
        }
        return commit_result;
    }
    return false;
}

bool IOFile::SetSize(u64 size) const {
    ASSERT(!IsMappedFile());
    if (file) {
        errno = 0;
        const auto set_size_result = ftruncate(fileno(file), s64(size)) == 0;
        if (!set_size_result) {
            const auto ec = std::error_code{errno, std::generic_category()};
            LOG_ERROR(Common_Filesystem, "Failed to resize the file at path={}, size={}, ec_message={}",
                PathToUTF8String(file_path), size, ec.message());
        }
        return set_size_result;
    }
    return false;
}

u64 IOFile::GetSize() const {
    if (IsMappedFile())
        return mmap_size;
    if (file) {
        // Flush any unwritten buffered data into the file prior to retrieving the file mmap_size.
        std::fflush(file);
        std::error_code ec;
        auto const file_size = fs::file_size(file_path, ec);
        if (ec) {
            LOG_ERROR(Common_Filesystem, "Failed to retrieve the file mmap_size of path={}, ec_message={}",
                PathToUTF8String(file_path), ec.message());
            return 0;
        }
        return file_size;
    }
    return 0;
}

bool IOFile::Seek(s64 offset, SeekOrigin origin) const {
    if (IsMappedFile()) {
        // fuck you to whoever made this method const
        switch (origin) {
        case SeekOrigin::SetOrigin:
            mmap_offset = s64(offset);
            break;
        case SeekOrigin::CurrentPosition:
            mmap_offset += s64(offset);
            break;
        case SeekOrigin::End:
            mmap_offset = s64(mmap_size) + s64(offset);
            break;
        }
        return true;
    }
    if (file) {
        errno = 0;
        const auto seek_result = fseeko(file, offset, ToSeekOrigin(origin)) == 0;
        if (!seek_result) {
            const auto ec = std::error_code{errno, std::generic_category()};
            LOG_ERROR(Common_Filesystem, "Failed to seek the file at path={}, offset={}, origin={}, ec_message={}",
                PathToUTF8String(file_path), offset, s64(origin), ec.message());
        }
        return seek_result;
    }
    return false;
}

s64 IOFile::Tell() const {
    if (IsMappedFile()) {
        errno = 0;
        return s64(mmap_offset);
    }
    if (file) {
        errno = 0;
        return ftello(file);
    }
    return 0;
}

} // namespace Common::FS
