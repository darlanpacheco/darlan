

#pragma once

#include "core/hle_kernel/k_auto_object.h"
#include "common/result.h"

namespace Kernel {

class KLightSession;

class KLightClientSession final : public KAutoObject {
    KERNEL_AUTOOBJECT_TRAITS(KLightClientSession, KAutoObject);

public:
    explicit KLightClientSession(KernelCore& kernel);
    ~KLightClientSession();

    void Initialize(KLightSession* parent) {
        m_parent = parent;
    }

    virtual void Destroy(KernelCore& kernel) override;

    const KLightSession* GetParent() const {
        return m_parent;
    }

    Result SendSyncRequest(KernelCore& kernel, u32* data);

    void OnServerClosed(KernelCore& kernel);

private:
    KLightSession* m_parent;
};

}
