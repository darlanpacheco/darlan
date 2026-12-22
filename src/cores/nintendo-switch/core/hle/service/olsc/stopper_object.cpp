
#include "core/hle/service/cmif_serialization.h"
#include "core/hle/service/olsc/stopper_object.h"

namespace Service::OLSC {

IStopperObject::IStopperObject(Core::System& system_) : ServiceFramework{system_, "IStopperObject"} {
}

IStopperObject::~IStopperObject() = default;

}
