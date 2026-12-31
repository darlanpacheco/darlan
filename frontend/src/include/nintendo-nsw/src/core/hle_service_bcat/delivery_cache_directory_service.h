

#pragma once

#include "core/file_sys_vfs/vfs.h"
#include "core/hle_service_bcat/bcat_types.h"
#include "core/hle_service/cmif_types.h"
#include "core/hle_service/service.h"

namespace Core {
class System;
}

namespace Service::BCAT {

class IDeliveryCacheDirectoryService final
    : public ServiceFramework<IDeliveryCacheDirectoryService> {
public:
    explicit IDeliveryCacheDirectoryService(Core::System& system_, FileSys::VirtualDir root_);
    ~IDeliveryCacheDirectoryService() override;

private:
    Result Open(const DirectoryName& dir_name_raw);
    Result Read(Out<s32> out_count,
                OutArray<DeliveryCacheDirectoryEntry, BufferAttr_HipcMapAlias> out_buffer);
    Result GetCount(Out<s32> out_count);

    FileSys::VirtualDir root;
    FileSys::VirtualDir current_dir;
};

}
