
#pragma once

#include <atomic>
#include <memory>
#include <string>
#include <vector>

#include "core/libraries_invitation_dialog/invitation_dialog.h"
#include "core/libraries_np_np_handler/np_handler.h"
#include "core/libraries_system/commondialog.h"

namespace Libraries::InvitationDialog {

struct DialogState {
    s32 mode = ORBIS_INVITATION_DIALOG_MODE_INVALID;
    CommonDialog::Result result = CommonDialog::Result::OK;
    bool user_editable = false;
    std::vector<std::string> selected_npids;
    char friend_filter[64] = {};
    std::vector<Libraries::Np::NpHandler::PendingInvitation> recv_invitations;
    int recv_selected = -1;
    std::string message;
    Libraries::UserService::OrbisUserServiceUserId user_id =
        Libraries::UserService::ORBIS_USER_SERVICE_USER_ID_INVALID;
    std::string session_id;
    void* callback_arg = nullptr;
    s32 error_code = 0;
    std::vector<Libraries::Np::OrbisNpOnlineId> online_ids;
    std::vector<Libraries::Np::OrbisNpAccountId> account_ids;
    std::vector<std::string> sent_online_ids;
    std::vector<Libraries::Np::OrbisNpAccountId> sent_account_ids;
};

class InvitationDialogUi final {
    bool first_render{false};
    CommonDialog::Status* status{nullptr};
    DialogState* state{nullptr};
    struct PendingAccept {
        std::atomic<bool> done{false};
        std::atomic<bool> success{false};
        std::string invitation_id;
    };
    struct PendingSend {
        std::atomic<bool> done{false};
        std::atomic<bool> success{false};
        std::vector<std::string> sent_npids;
        std::vector<Libraries::Np::OrbisNpAccountId> sent_account_ids;
    };
    std::shared_ptr<PendingAccept> pending_accept;
    std::shared_ptr<PendingSend> pending_send;

public:
    void Answer();
    explicit InvitationDialogUi(CommonDialog::Status* status = nullptr,
                                DialogState* state = nullptr);
    ~InvitationDialogUi();
    InvitationDialogUi(const InvitationDialogUi&) = delete;
    InvitationDialogUi& operator=(const InvitationDialogUi&) = delete;
    InvitationDialogUi(InvitationDialogUi&& other) noexcept;
    InvitationDialogUi& operator=(InvitationDialogUi&& other) noexcept;

    void Finish(CommonDialog::Result result);
};

}
