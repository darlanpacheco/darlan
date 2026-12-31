

#include "core/hle_service_filesystem_fsp/save_data_transfer_prohibiter.h"

namespace Service::FileSystem {

ISaveDataTransferProhibiter::ISaveDataTransferProhibiter(Core::System& system_)
    : ServiceFramework{system_, "ISaveDataTransferProhibiter"} {}

ISaveDataTransferProhibiter::~ISaveDataTransferProhibiter() = default;

}
