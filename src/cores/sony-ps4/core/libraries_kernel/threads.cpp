
#include "core/libraries_kernel/kernel.h"
#include "core/libraries_kernel/threads.h"
#include "core/libraries_kernel_threads/pthread.h"

namespace Libraries::Kernel {

void RegisterThreads(HleModuleDefinition& module) {
    RegisterBarrier(module);
    RegisterMutex(module);
    RegisterCond(module);
    RegisterRwlock(module);
    RegisterSemaphore(module);
    RegisterSpec(module);
    RegisterThreadAttr(module);
    RegisterThread(module);
    RegisterRtld(module);
    RegisterPthreadClean(module);
}

}
