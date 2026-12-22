
#pragma once

#include "core/file_sys/vfs/vfs.h"

namespace FileSys {

VirtualDir ExtractRomFS(VirtualFile file);

VirtualFile CreateRomFS(VirtualDir dir, VirtualDir ext = nullptr);

}
