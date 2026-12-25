

#pragma once

#include <filesystem>
#include <functional>

#include "common/common_funcs.h"

namespace Common::FS {

enum class FileAccessMode {
    Read = 1 << 0,
    Write = 1 << 1,
    ReadWrite = Read | Write,
    Append = 1 << 2,
    ReadAppend = Read | Append,
};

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

enum class DirEntryFilter {
    File = 1 << 0,
    Directory = 1 << 1,
    All = File | Directory,
};
DECLARE_ENUM_FLAG_OPERATORS(DirEntryFilter);

using DirEntryCallable = std::function<bool(const std::filesystem::directory_entry& entry)>;

}
