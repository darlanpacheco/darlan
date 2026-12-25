

#pragma once

#include "common/common_types.h"

namespace Service::Glue::Time {
class AlarmWorker;

class PmStateChangeHandler {
public:
    explicit PmStateChangeHandler(AlarmWorker& alarm_worker);

    AlarmWorker& m_alarm_worker;
    s32 m_priority{};
};
}
