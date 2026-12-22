
#pragma once

#include <filesystem>
#include <memory>

#include "common/fs/fs_types.h"
#include "common/fs/fs_util.h"

namespace Common::FS {

class IOFile;


[[nodiscard]] bool NewFile(const std::filesystem::path& path, u64 size = 0);


bool RemoveFile(const std::filesystem::path& path);


[[nodiscard]] bool RenameFile(const std::filesystem::path& old_path,
                              const std::filesystem::path& new_path);


[[nodiscard]] std::shared_ptr<IOFile> FileOpen(const std::filesystem::path& path,
                                               FileAccessMode mode,
                                               FileType type = FileType::BinaryFile,
                                               FileShareFlag flag = FileShareFlag::ShareReadOnly);



[[nodiscard]] bool CreateDir(const std::filesystem::path& path);


[[nodiscard]] bool CreateDirs(const std::filesystem::path& path);


[[nodiscard]] bool CreateParentDir(const std::filesystem::path& path);


[[nodiscard]] bool CreateParentDirs(const std::filesystem::path& path);


bool RemoveDir(const std::filesystem::path& path);


bool RemoveDirRecursively(const std::filesystem::path& path);


bool RemoveDirContentsRecursively(const std::filesystem::path& path);


[[nodiscard]] bool RenameDir(const std::filesystem::path& old_path,
                             const std::filesystem::path& new_path);


void IterateDirEntries(const std::filesystem::path& path, const DirEntryCallable& callback,
                       DirEntryFilter filter = DirEntryFilter::All);


void IterateDirEntriesRecursively(const std::filesystem::path& path,
                                  const DirEntryCallable& callback,
                                  DirEntryFilter filter = DirEntryFilter::All);



[[nodiscard]] bool Exists(const std::filesystem::path& path);


[[nodiscard]] bool IsFile(const std::filesystem::path& path);


[[nodiscard]] bool IsDir(const std::filesystem::path& path);


[[nodiscard]] std::filesystem::path GetCurrentDir();

[[nodiscard]] bool SetCurrentDir(const std::filesystem::path& path);


[[nodiscard]] std::filesystem::file_type GetEntryType(const std::filesystem::path& path);


[[nodiscard]] u64 GetSize(const std::filesystem::path& path);


[[nodiscard]] u64 GetFreeSpaceSize(const std::filesystem::path& path);


[[nodiscard]] u64 GetTotalSpaceSize(const std::filesystem::path& path);


}
