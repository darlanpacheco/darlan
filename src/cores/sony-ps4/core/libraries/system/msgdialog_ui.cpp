
#include <thread>
#include <utility>

#include "common/assert.h"
#include "msgdialog_ui.h"

using namespace Libraries::CommonDialog;
using namespace Libraries::MsgDialog;

MsgDialogState::MsgDialogState(const OrbisParam& param) {
    this->mode = param.mode;
    switch (mode) {
    case MsgDialogMode::USER_MSG: {
        ASSERT(param.userMsgParam);
        const auto& v = *param.userMsgParam;
        auto state = UserState{
            .type = v.buttonType,
            .msg = std::string(v.msg),
        };
        if (v.buttonType == ButtonType::TWO_BUTTONS) {
            ASSERT(v.buttonsParam);
            state.btn_param1 = std::string(v.buttonsParam->msg1);
            state.btn_param2 = std::string(v.buttonsParam->msg2);
        }
        this->state = state;
    } break;
    case MsgDialogMode::PROGRESS_BAR: {
        ASSERT(param.progBarParam);
        const auto& v = *param.progBarParam;
        this->state = ProgressState{
            .type = v.barType,
            .msg = std::string(v.msg),
            .progress = 0,
        };
    } break;
    case MsgDialogMode::SYSTEM_MSG: {
        ASSERT(param.sysMsgParam);
        const auto& v = *param.sysMsgParam;
        this->state = SystemState{
            .type = v.sysMsgType,
        };
    } break;
    default:
        UNREACHABLE_MSG("Unknown dialog mode");
    }
}

MsgDialogState::MsgDialogState(UserState mode) {
    this->mode = MsgDialogMode::USER_MSG;
    this->state = mode;
}

MsgDialogState::MsgDialogState(ProgressState mode) {
    this->mode = MsgDialogMode::PROGRESS_BAR;
    this->state = mode;
}

MsgDialogState::MsgDialogState(SystemState mode) {
    this->mode = MsgDialogMode::SYSTEM_MSG;
    this->state = mode;
}

MsgDialogUi::MsgDialogUi(MsgDialogState* state, Status* status, DialogResult* result)
    : state(state), status(status), result(result) {
    Answer();
}

MsgDialogUi::~MsgDialogUi() {
    Finish(ButtonId::INVALID);
}

MsgDialogUi::MsgDialogUi(MsgDialogUi&& other) noexcept
    : state(other.state), status(other.status), result(other.result) {
    other.state = nullptr;
    other.status = nullptr;
    other.result = nullptr;
}

MsgDialogUi& MsgDialogUi::operator=(MsgDialogUi other) {
    using std::swap;
    swap(state, other.state);
    swap(status, other.status);
    swap(result, other.result);
    Answer();
    return *this;
}

void MsgDialogUi::Answer() {
    if (status == nullptr || *status != Status::RUNNING || state == nullptr) {
        return;
    }
    if (state->GetMode() != MsgDialogMode::PROGRESS_BAR) {
        Finish(ButtonId::OK);
    }
}

void MsgDialogUi::Finish(ButtonId buttonId, Result r) {
    if (result) {
        result->result = r;
        result->buttonId = buttonId;
    }
    if (status) {
        *status = Status::FINISHED;
    }
    state = nullptr;
    status = nullptr;
    result = nullptr;
}

DialogResult Libraries::MsgDialog::ShowMsgDialog(MsgDialogState p_state, bool block) {
    static DialogResult result{};
    static Status status;
    static MsgDialogUi dialog;
    static MsgDialogState state;
    dialog = MsgDialogUi{};
    status = Status::RUNNING;
    state = std::move(p_state);
    dialog = MsgDialogUi(&state, &status, &result);
    if (block) {
        while (status == Status::RUNNING) {
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }
    }
    return result;
}
