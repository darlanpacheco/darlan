
#pragma once

#include "common/common_types.h"
#include "core/file_sys_vfs/vfs_types.h"

namespace FileSys::SystemArchive {

VirtualFile SynthesizeSystemArchive(u64 title_id);

}
