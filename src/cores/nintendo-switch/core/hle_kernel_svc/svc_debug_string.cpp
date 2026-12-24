

#include <condition_variable>
#include <mutex>
#include <optional>
#include <stop_token>
#include <thread>

#include "core/core.h"
#include "core/hle_kernel/k_thread.h"
#include "core/hle_kernel/svc.h"
#include "core/memory.h"

namespace Kernel::Svc {

Result OutputDebugString(Core::System& system, u64 address, u64 len) {
    R_SUCCEED_IF(len == 0);
    std::string msg_buffer(len, 0);
    GetCurrentMemory(system.Kernel()).ReadBlock(address, msg_buffer.data(), len);
    LOG_INFO(Debug_Emulated, "{}", msg_buffer);
    R_SUCCEED();
}

Result OutputDebugString64(Core::System& system, uint64_t debug_str, uint64_t len) {
    R_RETURN(OutputDebugString(system, debug_str, len));
}

Result OutputDebugString64From32(Core::System& system, uint32_t debug_str, uint32_t len) {
    R_RETURN(OutputDebugString(system, debug_str, len));
}

}
