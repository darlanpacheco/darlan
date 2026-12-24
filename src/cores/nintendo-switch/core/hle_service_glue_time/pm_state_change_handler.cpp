

#include "core/hle_service_glue_time/pm_state_change_handler.h"

namespace Service::Glue::Time {

PmStateChangeHandler::PmStateChangeHandler(AlarmWorker& alarm_worker)
    : m_alarm_worker{alarm_worker} {
}

}
