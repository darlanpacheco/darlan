
#pragma once

#include "core/file_sys_vfs/vfs.h"

namespace FileSys {

VirtualDir ExtractRomFS(VirtualFile file);

VirtualFile CreateRomFS(VirtualDir dir, VirtualDir ext = nullptr);

}
