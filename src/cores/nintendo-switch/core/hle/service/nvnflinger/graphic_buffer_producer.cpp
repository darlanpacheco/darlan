

#include "core/hle/service/nvnflinger/graphic_buffer_producer.h"
#include "core/hle/service/nvnflinger/parcel.h"

namespace Service::android {

QueueBufferInput::QueueBufferInput(InputParcel& parcel) {
    parcel.ReadFlattened(*this);
}

QueueBufferOutput::QueueBufferOutput() = default;

}
