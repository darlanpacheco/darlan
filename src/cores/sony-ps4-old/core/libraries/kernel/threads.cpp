
#include "core/libraries/kernel/kernel.h"
#include "core/libraries/kernel/threads.h"
#include "core/libraries/kernel/threads/pthread.h"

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
