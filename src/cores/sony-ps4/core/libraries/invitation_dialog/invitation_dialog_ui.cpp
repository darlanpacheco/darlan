
#include <algorithm>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "common/logging/log.h"
#include "core/libraries/invitation_dialog/invitation_dialog.h"
#include "core/libraries/invitation_dialog/invitation_dialog_ui.h"
#include "core/libraries/net/net.h"
#include "core/libraries/network/http.h"
#include "core/libraries/network/ssl.h"
#include "core/libraries/np/np_handler/np_handler.h"
#include "core/libraries/np/np_web_api/np_web_api.h"
#include "core/libraries/system/commondialog.h"

namespace Libraries::InvitationDialog {

using CommonDialog::Result;
using CommonDialog::Status;

InvitationDialogUi::InvitationDialogUi(Status* status, DialogState* state)
    : status(status), state(state) {
    if (status && *status == Status::RUNNING) {
        Answer();
    }
}

InvitationDialogUi::~InvitationDialogUi() {
    Finish(Result::OK);
}

InvitationDialogUi::InvitationDialogUi(InvitationDialogUi&& other) noexcept
    : first_render(other.first_render), status(other.status), state(other.state),
      pending_accept(std::move(other.pending_accept)), pending_send(std::move(other.pending_send)) {
    other.status = nullptr;
    other.state = nullptr;
}

InvitationDialogUi& InvitationDialogUi::operator=(InvitationDialogUi&& other) noexcept {
    first_render = other.first_render;
    status = other.status;
    state = other.state;
    pending_accept = std::move(other.pending_accept);
    pending_send = std::move(other.pending_send);
    other.status = nullptr;
    other.state = nullptr;
    if (status && *status == Status::RUNNING) {
        Answer();
    }
    return *this;
}

void InvitationDialogUi::Finish(Result result) {
    if (state) {
        state->result = result;
    }
    if (status) {
        *status = Status::FINISHED;
    }
    status = nullptr;
    
}

void InvitationDialogUi::Answer() {
    if (status && (*status == Status::RUNNING)) {
        Finish(Result::USER_CANCELED);
    }
}

}
