
#include "common/logging/log.h"
#include "core/libraries/error_codes.h"
#include "core/libraries/libs.h"
#include "core/libraries_np/np_sns_facebook_dialog.h"
#include "core/libraries_system/commondialog.h"

namespace Libraries::Np::NpSnsFacebookDialog {

Libraries::CommonDialog::Status PS4_SYSV_ABI sceNpSnsFacebookDialogUpdateStatus() {
    LOG_ERROR(Lib_NpSnsFacebookDialog, "(STUBBED) called");
    return Libraries::CommonDialog::Status::NONE;
}

void RegisterLib(HleModuleDefinition& module) {
    auto& lib = module.AddLibrary("libSceNpSnsFacebookDialog", 1, "libSceNpSnsFacebookDialog");
    lib.Export<&sceNpSnsFacebookDialogUpdateStatus>("fjV7C8H0Y8k");
};

}