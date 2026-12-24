
#pragma once

#include "audio_core/renderer_sink/sink_info_base.h"
#include "common/common_types.h"

namespace AudioCore::Renderer {
class CircularBufferSinkInfo : public SinkInfoBase {
public:
    CircularBufferSinkInfo();

    void CleanUp() override;

    void Update(BehaviorInfo::ErrorInfo& error_info, OutStatus& out_status,
                const InParameter& in_params, const PoolMapper& pool_mapper) override;

    void UpdateForCommandGeneration() override;
};
static_assert(sizeof(CircularBufferSinkInfo) <= sizeof(SinkInfoBase),
              "CircularBufferSinkInfo is too large!");

}
