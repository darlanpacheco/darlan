

#include "core/hle_kernel/k_auto_object.h"
#include "core/hle_kernel/kernel.h"

namespace Kernel {

KAutoObject* KAutoObject::Create(KAutoObject* obj) {
    obj->m_ref_count = 1;
    obj->m_class_token = obj->GetTypeObj().GetClassToken();
    return obj;
}

void KAutoObject::RegisterWithKernel(KernelCore& kernel) {
    kernel.RegisterKernelObject(this);
}

void KAutoObject::UnregisterWithKernel(KernelCore& kernel, KAutoObject* self) {
    kernel.UnregisterKernelObject(self);
}

}
