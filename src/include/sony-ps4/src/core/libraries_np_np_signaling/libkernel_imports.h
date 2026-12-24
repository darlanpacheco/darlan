
#pragma once

#include "core/libraries_kernel/memory.h"
#include "core/libraries_kernel/process.h"
#include "core/libraries/libs.h"

namespace Libraries::Np::NpSignaling {

struct LibkernelImports {
    Symbol<&Kernel::sceKernelGetCompiledSdkVersion, "WB66evu8bsU"> sceKernelGetCompiledSdkVersion;
    Symbol<&Kernel::sceKernelMapNamedFlexibleMemory, "mL8NDH86iQI"> sceKernelMapNamedFlexibleMemory;
    Symbol<&Kernel::sceKernelMunmap, "cQke9UuBQOk"> sceKernelMunmap;
};

extern const LibkernelImports* g_libkernel;

}
