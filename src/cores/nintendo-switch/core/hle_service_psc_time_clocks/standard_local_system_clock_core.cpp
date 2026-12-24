

#include "core/hle_service_psc_time_clocks/standard_local_system_clock_core.h"

namespace Service::PSC::Time {

void StandardLocalSystemClockCore::Initialize(const SystemClockContext& context, s64 time) {
    SteadyClockTimePoint time_point{};
    if (GetCurrentTimePoint(time_point) == ResultSuccess &&
        context.steady_time_point.IdMatches(time_point)) {
        SetContextAndWrite(context);
    } else if (SetCurrentTime(time) != ResultSuccess) {
        LOG_ERROR(Service_Time, "Failed to SetCurrentTime");
    }

    SetInitialized();
}

}
