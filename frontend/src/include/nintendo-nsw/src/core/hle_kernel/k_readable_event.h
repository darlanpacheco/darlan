

#pragma once

#include "core/hle_kernel/k_auto_object.h"
#include "core/hle_kernel/k_synchronization_object.h"
#include "core/hle_kernel/slab_helpers.h"
#include "common/result.h"

namespace Kernel {

class KernelCore;
class KEvent;

class KReadableEvent : public KSynchronizationObject {
    KERNEL_AUTOOBJECT_TRAITS(KReadableEvent, KSynchronizationObject);

public:
    explicit KReadableEvent(KernelCore& kernel);
    ~KReadableEvent() override;

    void Initialize(KernelCore& kernel, KEvent* parent);

    KEvent* GetParent() const {
        return m_parent;
    }

    Result Signal(KernelCore& kernel);
    Result Clear(KernelCore& kernel);
    bool IsSignaled(KernelCore& kernel) const override;
    void Destroy(KernelCore& kernel) override;
    Result Reset(KernelCore& kernel);

private:
    bool m_is_signaled{};
    KEvent* m_parent{};
};

}
