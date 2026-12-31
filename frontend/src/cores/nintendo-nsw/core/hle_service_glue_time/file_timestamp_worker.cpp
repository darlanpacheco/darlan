

#include "core/hle_service_glue_time/file_timestamp_worker.h"
#include "core/hle_service_psc_time/common.h"
#include "core/hle_service_psc_time/system_clock.h"
#include "core/hle_service_psc_time/time_zone_service.h"

namespace Service::Glue::Time {

void FileTimestampWorker::SetFilesystemPosixTime() {
    s64 time{};
    Service::PSC::Time::CalendarTime calendar_time{};
    Service::PSC::Time::CalendarAdditionalInfo additional_info{};

    if (m_initialized && m_system_clock->GetCurrentTime(&time) == ResultSuccess &&
        m_time_zone->ToCalendarTimeWithMyRule(&calendar_time, &additional_info, time) ==
            ResultSuccess) {
    }
}

}
