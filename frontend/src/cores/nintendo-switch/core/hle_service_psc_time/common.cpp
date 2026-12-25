

#include "core/core.h"
#include "core/hle_service_psc_time/common.h"

namespace Service::PSC::Time {
OperationEvent::OperationEvent(Core::System& system)
    : m_ctx{system, "Time:OperationEvent"}, m_event{
                                                m_ctx.CreateEvent("Time:OperationEvent:Event")} {}

OperationEvent::~OperationEvent() {
    m_ctx.CloseEvent(m_event);
}

}
