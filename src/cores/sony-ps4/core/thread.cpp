
#include <memory>

#include "common/alignment.h"
#include "common/arch.h"
#include "core/libraries/kernel/threads/pthread.h"
#include "thread.h"
#ifdef _WIN64
#include <windows.h>
#include "common/ntapi.h"
#else
#include <csignal>
#include <pthread.h>
#include <unistd.h>
#ifdef ARCH_X86_64
#include <xmmintrin.h>
#endif
#endif

#include <setjmp.h>

namespace Core {

extern "C" void* PS4_SYSV_ABI _runOnAnotherStack(void* arg, void* func, void* stack_pointer,
                                                 void* stack_limit,
                                                 void* stack_base) asm("_runOnAnotherStack");

namespace {

#ifndef _WIN64
thread_local jmp_buf* guest_exit_point = nullptr;
#endif

struct HostThreadStart {
    ThreadFunc func;
    void* arg;
};

void* StartOnHostStack(void* arg) {
    const auto start = *static_cast<HostThreadStart*>(arg);
    delete static_cast<HostThreadStart*>(arg);
    jmp_buf exit_point;
    void* result = nullptr;
    if (_setjmp(exit_point) == 0) {
        guest_exit_point = &exit_point;
        result = start.func(start.arg);
    }
    guest_exit_point = nullptr;
    return result;
}

struct NativeStackStart {
    NativeThread* thread;
    ThreadFunc func;
    void* arg;
    NativeStack stack;
};

void PS4_SYSV_ABI CallOnGuestStack(void* arg) {
    auto start = std::unique_ptr<NativeStackStart>{static_cast<NativeStackStart*>(arg)};
    const auto func = start->func;
    void* const thread_arg = start->arg;
    start.reset();
    func(thread_arg);
}

#ifdef WIN32
DWORD StartOnGuestStack(void* arg) {
#else
void* StartOnGuestStack(void* arg) {
#endif
    auto* start = static_cast<NativeStackStart*>(arg);
    NativeThread* const thread = start->thread;
    const NativeStack stack = start->stack;
    thread->Initialize();
#ifndef WIN32
    jmp_buf exit_point;
    if (_setjmp(exit_point) == 0) {
        guest_exit_point = &exit_point;
        _runOnAnotherStack(start, reinterpret_cast<void*>(CallOnGuestStack), stack.stack_pointer,
                           stack.stack_limit, stack.stack_base);
    }
    guest_exit_point = nullptr;
#else
    _runOnAnotherStack(start, reinterpret_cast<void*>(CallOnGuestStack), stack.stack_pointer,
                       stack.stack_limit, stack.stack_base);
#endif
#ifdef WIN32
    return 0;
#else
    return nullptr;
#endif
}

}

static constexpr u32 ORBIS_MXCSR = 0x9fc0;
static constexpr u32 ORBIS_FPUCW = 0x037f;

NativeThread::NativeThread() : native_handle{0} {}

NativeThread::~NativeThread() {}

int NativeThread::Create(ThreadFunc func, void* arg, const NativeStack* stack) {
    if (stack != nullptr) {
        auto* start = new NativeStackStart{this, func, arg, *stack};
#ifndef _WIN64
        pthread_t* pthr = reinterpret_cast<pthread_t*>(&native_handle);
        const int ret = pthread_create(pthr, nullptr, StartOnGuestStack, start);
        if (ret != 0) {
            delete start;
        }
        return ret;
#else
        native_handle =
            CreateThread(nullptr, 0, StartOnGuestStack, start, CREATE_SUSPENDED, nullptr);
        if (native_handle == nullptr) {
            const int ret = GetLastError();
            delete start;
            return ret;
        }
        ResumeThread(native_handle);
        return 0;
#endif
    }
#ifndef _WIN64
    pthread_t* pthr = reinterpret_cast<pthread_t*>(&native_handle);
    auto* start = new HostThreadStart{func, arg};
    const int ret = pthread_create(pthr, nullptr, StartOnHostStack, start);
    if (ret != 0) {
        delete start;
    }
    return ret;
#else
    native_handle = CreateThread(nullptr, 0, func, arg, CREATE_SUSPENDED, nullptr);
    if (native_handle == nullptr) {
        return GetLastError();
    }
    ResumeThread(native_handle);
    return 0;
#endif
}

void NativeThread::Exit() {
    if (!native_handle) {
        return;
    }

    tid = 0;

#ifdef _WIN64
    native_handle = nullptr;
    ExitThread(0);
#else
    constexpr stack_t sig_stack = {
        .ss_flags = SS_DISABLE,
    };
    sigaltstack(&sig_stack, nullptr);

    if (sig_stack_ptr) {
        free(sig_stack_ptr);
        sig_stack_ptr = nullptr;
    }
    if (guest_exit_point != nullptr) {
        _longjmp(*guest_exit_point, 1);
    }
    pthread_exit(nullptr);
#endif
}

void NativeThread::Initialize() {
#ifdef ARCH_X86_64
    _mm_setcsr(ORBIS_MXCSR);
    asm volatile("fldcw %0" : : "m"(ORBIS_FPUCW));
#endif
#if _WIN64
    tid = GetCurrentThreadId();
#else
    tid = (u64)pthread_self();

    const size_t page_size = getpagesize();
    const size_t sig_stack_size = Common::AlignUp(std::max<size_t>(64_KB, MINSIGSTKSZ), page_size);
    ASSERT_MSG(posix_memalign(&sig_stack_ptr, page_size, sig_stack_size) == 0,
               "Failed to allocate signal stack: {}", errno);

    stack_t sig_stack;
    sig_stack.ss_sp = sig_stack_ptr;
    sig_stack.ss_size = sig_stack_size;
    sig_stack.ss_flags = 0;
    ASSERT_MSG(sigaltstack(&sig_stack, nullptr) == 0, "Failed to set signal stack: {}", errno);
#endif
}

}
