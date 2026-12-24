
#include "common/assert.h"
#include "core/kernel/kernel.h"
#include "core/libraries_kernel_threads/pthread.h"
#include "core/libraries_kernel_threads/thread_state.h"

namespace Libraries::Kernel {

static constexpr size_t RoundUp(size_t size) {
    if (size % ThrPageSize != 0) {
        size = ((size / ThrPageSize) + 1) * ThrPageSize;
    }
    return size;
}

int ThreadState::CreateStack(PthreadAttr* attr) {
    if ((attr->stackaddr_attr) != nullptr) {
        attr->guardsize_attr = 0;
        attr->flags |= PthreadAttrFlags::StackUser;
        return 0;
    }

    size_t stacksize = RoundUp(attr->stacksize_attr);
    size_t guardsize = RoundUp(attr->guardsize_attr);

    attr->stackaddr_attr = nullptr;
    attr->flags &= ~PthreadAttrFlags::StackUser;

    thread_list_lock.lock();

    if (stacksize == ThrStackDefault && guardsize == ThrGuardDefault) {
        if (!dstackq.empty()) {
            Stack* spare_stack = dstackq.top();
            dstackq.pop();
            attr->stackaddr_attr = spare_stack->stackaddr;
        }
    }
    else {
        const auto it = std::ranges::find_if(mstackq, [&](Stack* stack) {
            return stack->stacksize == stacksize && stack->guardsize == guardsize;
        });
        if (it != mstackq.end()) {
            attr->stackaddr_attr = (*it)->stackaddr;
            mstackq.erase(it);
        }
    }

    if (attr->stackaddr_attr != nullptr) {
        std::memset(attr->stackaddr_attr, 0, stacksize);
        thread_list_lock.unlock();
        return 0;
    }

    if (last_stack == 0) {
        static constexpr VAddr UsrStack = 0x7eeffc000;
        last_stack = UsrStack - ThrStackInitial - ThrGuardDefault;
    }

    VAddr stackaddr = last_stack - stacksize;

    static constexpr size_t AdditionalStack = 128_KB;
    VAddr reserve_addr = stackaddr - AdditionalStack - guardsize;

    last_stack -= (stacksize + AdditionalStack + guardsize);

    thread_list_lock.unlock();

    auto* memory = Core::Memory::Instance();
    Core::KernelError ret =
        memory->MapMemory(&stackaddr, stacksize, Core::MemoryProt::CpuReadWrite,
                          Core::MemoryMapFlags::Stack | Core::MemoryMapFlags::Anon, -1, 0, "");
    ASSERT_MSG(ret == Core::KernelError::Ok, "Unable to map stack memory");

    VAddr additional_addr = reserve_addr + guardsize;
    ret = memory->MapMemory(&additional_addr, AdditionalStack, Core::MemoryProt::CpuReadWrite,
                            Core::MemoryMapFlags::Fixed | Core::MemoryMapFlags::NoOverwrite |
                                Core::MemoryMapFlags::Anon | Core::MemoryMapFlags::System,
                            -1, 0, "");
    ASSERT_MSG(ret == Core::KernelError::Ok, "Unable to map additional stack space");

    if (guardsize != 0) {
        ret = memory->MapMemory(&reserve_addr, guardsize, Core::MemoryProt::NoAccess,
                                Core::MemoryMapFlags::Fixed | Core::MemoryMapFlags::NoOverwrite |
                                    Core::MemoryMapFlags::Void,
                                -1, 0, "stack guard");
        ASSERT_MSG(ret == Core::KernelError::Ok, "Unable to map guard page");
    }
    attr->stackaddr_attr = (void*)stackaddr;

    if (attr->stackaddr_attr != nullptr) {
        std::memset(attr->stackaddr_attr, 0, stacksize);
        return 0;
    }
    return -1;
}

void* AllocateSystemStack(size_t size) {
    auto* memory = Core::Memory::Instance();
    VAddr addr = memory->GetAddressSpace().SystemReservedVirtualBase();
    const auto ret =
        memory->MapMemory(&addr, size, Core::MemoryProt::CpuReadWrite,
                          Core::MemoryMapFlags::Anon | Core::MemoryMapFlags::System, -1, 0, "");
    ASSERT_MSG(ret == Core::KernelError::Ok, "Unable to map system stack memory");
    return reinterpret_cast<void*>(addr);
}

void FreeSystemStack(void* addr, size_t size) {
    Core::Memory::Instance()->UnmapMemory(reinterpret_cast<VAddr>(addr), size);
}

void ThreadState::FreeStack(PthreadAttr* attr) {
    if (!attr || True(attr->flags & PthreadAttrFlags::StackUser) || !attr->stackaddr_attr) {
        return;
    }

    auto* stack_base = static_cast<char*>(attr->stackaddr_attr);
    auto* spare_stack = reinterpret_cast<Stack*>(stack_base + attr->stacksize_attr - sizeof(Stack));
    spare_stack->stacksize = RoundUp(attr->stacksize_attr);
    spare_stack->guardsize = RoundUp(attr->guardsize_attr);
    spare_stack->stackaddr = attr->stackaddr_attr;

    if (spare_stack->stacksize == ThrStackDefault && spare_stack->guardsize == ThrGuardDefault) {
        dstackq.push(spare_stack);
    } else {
        mstackq.push_back(spare_stack);
    }
    attr->stackaddr_attr = nullptr;
}

}
