

#pragma once

namespace Kernel {
class KernelCore;
class KEvent;
class KReadableEvent;
}

namespace Service {

namespace KernelHelpers {
class ServiceContext;
}

class Event {
public:
    explicit Event(KernelHelpers::ServiceContext& ctx);
    ~Event();

    void Signal(Kernel::KernelCore& kernel) noexcept;
    void Clear(Kernel::KernelCore& kernel) noexcept;
    Kernel::KReadableEvent* GetHandle() noexcept;

private:
    KernelHelpers::ServiceContext& ctx;
    Kernel::KEvent* m_event;
};

}
