
#include <sys/types.h>
#include <sys/sysinfo.h>

#include "common/memory_detect.h"

namespace Common {

static MemoryInfo Detect() {
    MemoryInfo mem_info{};

    struct sysinfo meminfo;
    sysinfo(&meminfo);
    mem_info.TotalPhysicalMemory = meminfo.totalram;
    mem_info.TotalSwapMemory = meminfo.totalswap;

    return mem_info;
}

const MemoryInfo& GetMemInfo() {
    static MemoryInfo mem_info = Detect();
    return mem_info;
}

}
