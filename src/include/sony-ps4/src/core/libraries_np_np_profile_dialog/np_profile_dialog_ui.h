
#pragma once

#include <memory>
#include <string>
#include <variant>
#include "common/fixed_value.h"
#include "common/types.h"
#include "core/libraries_system/commondialog.h"
#include "np_profile_dialog.h"

namespace Libraries::Np::NpProfileDialog {

struct NpProfileDialogState {
    std::string onlineId;
    OrbisNpAccountId accountId{};
    bool hasAccountId{false};
    OrbisNpProfileDialogMode mode{OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_INVALID};
    int userId{};
    s32 griefReportItems{};
};

struct DialogRuntime;

class NpProfileDialogUi {
public:
    void Answer();
    explicit NpProfileDialogUi(NpProfileDialogState* state = nullptr,
                               CommonDialog::Status* status = nullptr,
                               OrbisNpProfileDialogResult* result = nullptr);
    ~NpProfileDialogUi();

    NpProfileDialogUi(const NpProfileDialogUi& other) = delete;
    NpProfileDialogUi(NpProfileDialogUi&& other) noexcept;
    NpProfileDialogUi& operator=(NpProfileDialogUi other);

    void Finish(CommonDialog::Result user_action);

private:
    NpProfileDialogState* state{};
    CommonDialog::Status* status{};
    OrbisNpProfileDialogResult* result{};
    bool first_render{false};
    float open_alpha{0.0f};
    std::unique_ptr<DialogRuntime> rt;
};

}
