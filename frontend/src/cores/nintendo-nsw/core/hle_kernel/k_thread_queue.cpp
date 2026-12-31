

#include "core/hle_kernel/k_hardware_timer.h"
#include "core/hle_kernel/k_thread_queue.h"
#include "core/hle_kernel/kernel.h"

namespace Kernel {

void KThreadQueue::NotifyAvailable(KernelCore& kernel, KThread* waiting_thread, KSynchronizationObject* signaled_object, Result wait_result) {
    UNREACHABLE();
}

void KThreadQueue::EndWait(KernelCore& kernel, KThread* waiting_thread, Result wait_result) {
    waiting_thread->SetWaitResult(wait_result);

    waiting_thread->SetState(kernel, ThreadState::Runnable);

    waiting_thread->ClearWaitQueue();

    if (m_hardware_timer != nullptr) {
        m_hardware_timer->CancelTask(waiting_thread);
    }
}

void KThreadQueue::CancelWait(KernelCore& kernel, KThread* waiting_thread, Result wait_result, bool cancel_timer_task) {
    waiting_thread->SetWaitResult(wait_result);

    waiting_thread->SetState(kernel, ThreadState::Runnable);

    waiting_thread->ClearWaitQueue();

    if (cancel_timer_task && m_hardware_timer != nullptr) {
        m_hardware_timer->CancelTask(waiting_thread);
    }
}

void KThreadQueueWithoutEndWait::EndWait(KernelCore& kernel, KThread* waiting_thread, Result wait_result) {
    UNREACHABLE();
}

}
