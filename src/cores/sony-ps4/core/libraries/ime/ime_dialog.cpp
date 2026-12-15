#include "common/logging/log.h"
#include "core/libraries/error_codes.h"
#include "core/libraries/ime/ime_dialog.h"
#include "core/libraries/libs.h"

namespace Libraries::ImeDialog {

static OrbisImeDialogStatus g_ime_dlg_status = OrbisImeDialogStatus::None;

Error PS4_SYSV_ABI sceImeDialogAbort() {
    g_ime_dlg_status = OrbisImeDialogStatus::None;
    return Error::OK;
}

Error PS4_SYSV_ABI sceImeDialogForceClose() {
    g_ime_dlg_status = OrbisImeDialogStatus::None;
    return Error::OK;
}

Error PS4_SYSV_ABI sceImeDialogForTestFunction() {
    return Error::OK;
}

int PS4_SYSV_ABI sceImeDialogGetCurrentStarState(s64 param_1) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDialogGetPanelPositionAndForm(OrbisImePositionAndForm* posForm) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeDialogGetPanelSize(const OrbisImeDialogParam* param, u32* width, u32* height) {
    return Error::OK;
}

Error PS4_SYSV_ABI sceImeDialogGetPanelSizeExtended(const OrbisImeDialogParam* param, const OrbisImeParamExtended* extended, u32* width, u32* height) {
    return Error::OK;
}

Error PS4_SYSV_ABI sceImeDialogGetResult(OrbisImeDialogResult* result) {
    if (result == nullptr) {
        return Error::INVALID_ADDRESS;
    }
    result->endstatus = OrbisImeDialogEndStatus::UserCanceled;
    return Error::OK;
}

OrbisImeDialogStatus PS4_SYSV_ABI sceImeDialogGetStatus() {
    return g_ime_dlg_status;
}

Error PS4_SYSV_ABI sceImeDialogInit(OrbisImeDialogParam* param, OrbisImeParamExtended* extended) {
    g_ime_dlg_status = OrbisImeDialogStatus::Finished;
    return Error::OK;
}

int PS4_SYSV_ABI sceImeDialogInitInternal(OrbisImeDialogParam* param, OrbisImeParamExtended* extended) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDialogInitInternal2(int* param_1, u32* param_2, u32 param_3, u64 param_4) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDialogInitInternal3(int* param_1, u32* param_2, u32 param_3, u64 param_4, u32 param_5, u32 param_6) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDialogSetPanelPosition(s32 posx, s32 posy) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeDialogTerm() {
    g_ime_dlg_status = OrbisImeDialogStatus::None;
    return Error::OK;
}

void RegisterLib(HleModuleDefinition& module) {

    auto& lib = module.AddLibrary("libSceImeDialog", 1, "libSceImeDialog");
    lib.Export<&sceImeDialogAbort>("oBmw4xrmfKs");
    lib.Export<&sceImeDialogForceClose>("bX4H+sxPI-o");
    lib.Export<&sceImeDialogForTestFunction>("UFcyYDf+e88");
    lib.Export<&sceImeDialogGetCurrentStarState>("fy6ntM25pEc");
    lib.Export<&sceImeDialogGetPanelPositionAndForm>("8jqzzPioYl8");
    lib.Export<&sceImeDialogGetPanelSize>("wqsJvRXwl58");
    lib.Export<&sceImeDialogGetPanelSizeExtended>("CRD+jSErEJQ");
    lib.Export<&sceImeDialogGetResult>("x01jxu+vxlc");
    lib.Export<&sceImeDialogGetStatus>("IADmD4tScBY");
    lib.Export<&sceImeDialogInit>("NUeBrN7hzf0");
    lib.Export<&sceImeDialogInitInternal>("KR6QDasuKco");
    lib.Export<&sceImeDialogInitInternal2>("oe92cnJQ9HE");
    lib.Export<&sceImeDialogInitInternal3>("IoKIpNf9EK0");
    lib.Export<&sceImeDialogSetPanelPosition>("-2WqB87KKGg");
    lib.Export<&sceImeDialogTerm>("gyTyVn+bXMw");
};

}
