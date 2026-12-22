
#include "video_core/gpu_logging/qualcomm_debug.h"
#include "common/logging.h"

namespace GPU::Logging::Qualcomm {

bool QualcommDebugger::is_initialized = false;

void QualcommDebugger::Initialize() {
    if (is_initialized) {
        return;
    }

    is_initialized = true;
    LOG_INFO(Render_Vulkan, "[Qualcomm Debug] Initialized (stub)");
}

std::string QualcommDebugger::GetDebugInfo() {
    return "Qualcomm debug info not yet implemented";
}

}
