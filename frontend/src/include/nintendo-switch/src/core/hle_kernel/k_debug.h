

#pragma once

#include "core/hle_kernel/k_auto_object.h"
#include "core/hle_kernel/slab_helpers.h"

namespace Kernel {

class KDebug final : public KAutoObjectWithSlabHeapAndContainer<KDebug, KAutoObjectWithList> {
    KERNEL_AUTOOBJECT_TRAITS(KDebug, KAutoObject);

public:
    explicit KDebug(KernelCore& kernel) : KAutoObjectWithSlabHeapAndContainer{kernel} {}

    static void PostDestroy(KernelCore& kernel, uintptr_t arg) {}
};

}
