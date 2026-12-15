#include "common/logging/log.h"
#include "core/kernel/dynlib.h"
#include "core/libraries/error_codes.h"
#include "core/libraries/ime/ime.h"
#include "core/libraries/libs.h"

namespace Libraries::Ime {

int PS4_SYSV_ABI FinalizeImeModule() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI InitializeImeModule() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeCheckFilterText(char16_t* text, bool repair) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeCheckRemoteEventParam(OrbisImeEvent* event, bool repair) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeCheckUpdateTextInfo(OrbisImeEditText* text, bool repair) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeClose() {
    return Error::NOT_OPENED;
}

int PS4_SYSV_ABI sceImeConfigGet() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeConfigSet() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeConfirmCandidate(s32 index) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDicAddWord() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDicDeleteLearnDics() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDicDeleteUserDics() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDicDeleteWord() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDicGetWords() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDicReplaceWord() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeDisableController() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeFilterText() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeForTestFunction() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeGetPanelPositionAndForm(OrbisImePositionAndForm* posForm) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeGetPanelSize(const OrbisImeParam* param, u32* width, u32* height) {
    return Error::NOT_OPENED;
}

Error PS4_SYSV_ABI sceImeKeyboardClose(Libraries::UserService::OrbisUserServiceUserId userId) {
    return Error::NOT_OPENED;
}

int PS4_SYSV_ABI sceImeKeyboardGetInfo(u32 resourceId, OrbisImeKeyboardInfo* info) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeKeyboardGetResourceId(Libraries::UserService::OrbisUserServiceUserId userId, OrbisImeKeyboardResourceIdArray* resourceIdArray) {
    return Error::NOT_OPENED;
}

Error PS4_SYSV_ABI sceImeKeyboardOpen(Libraries::UserService::OrbisUserServiceUserId userId, const OrbisImeKeyboardParam* param) {
    return Error::NOT_OPENED;
}

int PS4_SYSV_ABI sceImeKeyboardOpenInternal() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeKeyboardSetMode(Libraries::UserService::OrbisUserServiceUserId userId, u32 mode) {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeKeyboardUpdate(OrbisImeEventHandler handler) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeOpen(const OrbisImeParam* param, const OrbisImeParamExtended* extended) {
    return Error::NOT_OPENED;
}

int PS4_SYSV_ABI sceImeOpenInternal() {
    return ORBIS_OK;
}

void PS4_SYSV_ABI sceImeParamInit(OrbisImeParam* param) {
    if (param) {
        *param = {};
    }
}

int PS4_SYSV_ABI sceImeSetCandidateIndex(s32 index) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeSetCaret(const OrbisImeCaret* caret) {
    return Error::NOT_OPENED;
}

Error PS4_SYSV_ABI sceImeSetText(const char16_t* text, u32 length) {
    return Error::NOT_OPENED;
}

int PS4_SYSV_ABI sceImeSetTextGeometry(OrbisImeTextAreaMode mode, const OrbisImeTextGeometry* geometry) {
    return ORBIS_OK;
}

Error PS4_SYSV_ABI sceImeUpdate(OrbisImeEventHandler handler) {
    return Error::NOT_OPENED;
}

int PS4_SYSV_ABI sceImeVshClearPreedit() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshClose() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshConfirmPreedit() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshDisableController() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshGetPanelPositionAndForm() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshInformConfirmdString() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshInformConfirmdString2() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshOpen() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSendTextInfo() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSetCaretGeometry() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSetCaretIndexInPreedit() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSetPanelPosition() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSetParam() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSetPreeditGeometry() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSetSelectGeometry() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshSetSelectionText() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshUpdate() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshUpdateContext() {
    return ORBIS_OK;
}

int PS4_SYSV_ABI sceImeVshUpdateContext2() {
    return ORBIS_OK;
}

void RegisterLib(HleModuleDefinition& module) {

    auto& lib = module.AddLibrary("libSceIme", 1, "libSceIme");
    lib.Export<&FinalizeImeModule>("mN+ZoSN-8hQ");
    lib.Export<&InitializeImeModule>("uTW+63goeJs");
    lib.Export<&sceImeCheckFilterText>("Lf3DeGWC6xg");
    lib.Export<&sceImeCheckRemoteEventParam>("zHuMUGb-AQI");
    lib.Export<&sceImeCheckUpdateTextInfo>("OTb0Mg+1i1k");
    lib.Export<&sceImeClose>("TmVP8LzcFcY");
    lib.Export<&sceImeConfigGet>("Ho5NVQzpKHo");
    lib.Export<&sceImeConfigSet>("P5dPeiLwm-M");
    lib.Export<&sceImeConfirmCandidate>("tKLmVIUkpyM");
    lib.Export<&sceImeDicAddWord>("NYDsL9a0oEo");
    lib.Export<&sceImeDicDeleteLearnDics>("l01GKoyiQrY");
    lib.Export<&sceImeDicDeleteUserDics>("E2OcGgi-FPY");
    lib.Export<&sceImeDicDeleteWord>("JAiMBkOTYKI");
    lib.Export<&sceImeDicGetWords>("JoPdCUXOzMU");
    lib.Export<&sceImeDicReplaceWord>("FuEl46uHDyo");
    lib.Export<&sceImeDisableController>("E+f1n8e8DAw");
    lib.Export<&sceImeFilterText>("evjOsE18yuI");
    lib.Export<&sceImeForTestFunction>("wVkehxutK-U");
    lib.Export<&sceImeGetPanelPositionAndForm>("T6FYjZXG93o");
    lib.Export<&sceImeGetPanelSize>("ziPDcIjO0Vk");
    lib.Export<&sceImeKeyboardClose>("PMVehSlfZ94");
    lib.Export<&sceImeKeyboardGetInfo>("VkqLPArfFdc");
    lib.Export<&sceImeKeyboardGetResourceId>("dKadqZFgKKQ");
    lib.Export<&sceImeKeyboardOpen>("eaFXjfJv3xs");
    lib.Export<&sceImeKeyboardOpenInternal>("oYkJlMK51SA");
    lib.Export<&sceImeKeyboardSetMode>("ua+13Hk9kKs");
    lib.Export<&sceImeKeyboardUpdate>("3Hx2Uw9xnv8");
    lib.Export<&sceImeOpen>("RPydv-Jr1bc");
    lib.Export<&sceImeOpenInternal>("16UI54cWRQk");
    lib.Export<&sceImeParamInit>("WmYDzdC4EHI");
    lib.Export<&sceImeSetCandidateIndex>("TQaogSaqkEk");
    lib.Export<&sceImeSetCaret>("WLxUN2WMim8");
    lib.Export<&sceImeSetText>("ieCNrVrzKd4");
    lib.Export<&sceImeSetTextGeometry>("TXYHFRuL8UY");
    lib.Export<&sceImeUpdate>("-4GCfYdNF1s");
    lib.Export<&sceImeVshClearPreedit>("oOwl47ouxoM");
    lib.Export<&sceImeVshClose>("gtoTsGM9vEY");
    lib.Export<&sceImeVshConfirmPreedit>("wTKF4mUlSew");
    lib.Export<&sceImeVshDisableController>("rM-1hkuOhh0");
    lib.Export<&sceImeVshGetPanelPositionAndForm>("42xMaQ+GLeQ");
    lib.Export<&sceImeVshInformConfirmdString>("ZmmV6iukhyo");
    lib.Export<&sceImeVshInformConfirmdString2>("EQBusz6Uhp8");
    lib.Export<&sceImeVshOpen>("LBicRa-hj3A");
    lib.Export<&sceImeVshSendTextInfo>("-IAOwd2nO7g");
    lib.Export<&sceImeVshSetCaretGeometry>("qDagOjvJdNk");
    lib.Export<&sceImeVshSetCaretIndexInPreedit>("tNOlmxee-Nk");
    lib.Export<&sceImeVshSetPanelPosition>("rASXozKkQ9g");
    lib.Export<&sceImeVshSetParam>("idvMaIu5H+k");
    lib.Export<&sceImeVshSetPreeditGeometry>("ga5GOgThbjo");
    lib.Export<&sceImeVshSetSelectGeometry>("RuSca8rS6yA");
    lib.Export<&sceImeVshSetSelectionText>("J7COZrgSFRA");
    lib.Export<&sceImeVshUpdate>("WqAayyok5p0");
    lib.Export<&sceImeVshUpdateContext>("O7Fdd+Oc-qQ");
    lib.Export<&sceImeVshUpdateContext2>("fwcPR7+7Rks");
};

}
