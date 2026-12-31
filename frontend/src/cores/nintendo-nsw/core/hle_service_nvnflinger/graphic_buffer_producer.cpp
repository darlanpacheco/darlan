

#include "core/hle_service_nvnflinger/graphic_buffer_producer.h"
#include "core/hle_service_nvnflinger/parcel.h"

namespace Service::android {

QueueBufferInput::QueueBufferInput(InputParcel& parcel) {
    parcel.ReadFlattened(*this);
}

QueueBufferOutput::QueueBufferOutput() = default;

}
