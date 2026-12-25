

#pragma once

#include <chrono>

#include "common/result.h"
#include "core/hle_service_psc_time_clocks/context_writers.h"
#include "core/hle_service_psc_time_clocks/steady_clock_core.h"
#include "core/hle_service_psc_time_clocks/system_clock_core.h"
#include "core/hle_service_psc_time/common.h"

namespace Service::PSC::Time {

class StandardNetworkSystemClockCore : public SystemClockCore {
public:
    explicit StandardNetworkSystemClockCore(SteadyClockCore& steady_clock)
        : SystemClockCore{steady_clock} {}
    ~StandardNetworkSystemClockCore() override = default;

    void Initialize(const SystemClockContext& context, s64 accuracy);
    bool IsAccuracySufficient();

private:
    s64 m_sufficient_accuracy{
        std::chrono ::duration_cast<std::chrono::nanoseconds>(std::chrono::days(10)).count()};
};

}
