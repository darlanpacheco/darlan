

#pragma once

#include "core/file_sys_fsa/fs_i_directory.h"
#include "core/file_sys_vfs/vfs.h"
#include "core/hle_service/cmif_types.h"
#include "core/hle_service_filesystem/filesystem.h"
#include "core/hle_service/service.h"

namespace FileSys {
struct DirectoryEntry;
}

namespace Service::FileSystem {

class IDirectory final : public ServiceFramework<IDirectory> {
public:
    explicit IDirectory(Core::System& system_, FileSys::VirtualDir directory_,
                        FileSys::OpenDirectoryMode mode);

private:
    std::unique_ptr<FileSys::Fsa::IDirectory> backend;

    Result Read(Out<s64> out_count,
                const OutArray<FileSys::DirectoryEntry, BufferAttr_HipcMapAlias> out_entries);
    Result GetEntryCount(Out<s64> out_count);
};

}
