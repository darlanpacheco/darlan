

#pragma once

#include "common/result.h"
#include "core/hle_service_psc_time_clocks/context_writers.h"
#include "core/hle_service_psc_time_clocks/steady_clock_core.h"
#include "core/hle_service_psc_time_clocks/system_clock_core.h"
#include "core/hle_service_psc_time/common.h"

namespace Service::PSC::Time {

class StandardLocalSystemClockCore : public SystemClockCore {
public:
    explicit StandardLocalSystemClockCore(SteadyClockCore& steady_clock)
        : SystemClockCore{steady_clock} {}
    ~StandardLocalSystemClockCore() override = default;

    void Initialize(const SystemClockContext& context, s64 time);
};

}
