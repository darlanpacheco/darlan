
#include <algorithm>
#include <cctype>
#include <ctime>
#include <string>
#include <thread>
#include <fmt_include_fmt/format.h>

#include "common/logging/log.h"
#include "common/stb.h"
#include "core/libraries_game_custom_data_dialog/game_custom_data_dialog_ui.h"
#include "core/libraries_np_np_handler/np_handler.h"

namespace Libraries::GameCustomDataDialog {

using CommonDialog::Result;
using CommonDialog::Status;
using Libraries::Np::NpHandler;

namespace {


std::string ToLower(std::string v) {
    std::transform(v.begin(), v.end(), v.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return v;
}

std::string DescribeExpiry(s32 minutes) {
    if (minutes <= 0) {
        return "never";
    }
    if (minutes % (24 * 60) == 0) {
        const s32 days = minutes / (24 * 60);
        return fmt::format("in {} day{}", days, days == 1 ? "" : "s");
    }
    if (minutes % 60 == 0) {
        const s32 hours = minutes / 60;
        return fmt::format("in {} hour{}", hours, hours == 1 ? "" : "s");
    }
    return fmt::format("in {} minute{}", minutes, minutes == 1 ? "" : "s");
}

std::string Join(const std::vector<std::string>& items) {
    std::string out;
    for (const auto& item : items) {
        out += (out.empty() ? "" : ", ") + item;
    }
    return out;
}

std::string NowRfc3339() {
    const std::time_t now = std::time(nullptr);
    std::tm utc{};
#ifdef _WIN32
    gmtime_s(&utc, &now);
#else
    gmtime_r(&now, &utc);
#endif
    char buf[32];
    std::strftime(buf, sizeof(buf), "%Y-%m-%dT%H:%M:%SZ", &utc);
    return buf;
}

std::string ShortDate(const std::string& rfc3339) {
    if (rfc3339.size() < 16) {
        return rfc3339;
    }
    return rfc3339.substr(0, 10) + " " + rfc3339.substr(11, 5) + " UTC";
}

}

GameCustomDataDialogUi::GameCustomDataDialogUi(Status* status, DialogState* state)
    : status(status), state(state) {
    if (status && *status == Status::RUNNING) {
        Answer();
    }
}

GameCustomDataDialogUi::~GameCustomDataDialogUi() {
    Finish(Result::USER_CANCELED);
}

GameCustomDataDialogUi::GameCustomDataDialogUi(GameCustomDataDialogUi&& other) noexcept
    : first_render(other.first_render), status(other.status), state(other.state),
      pending_send(std::move(other.pending_send)), pending_list(std::move(other.pending_list)),
      list_loaded(other.list_loaded), error(std::move(other.error)) {
    other.status = nullptr;
    other.state = nullptr;
}

GameCustomDataDialogUi& GameCustomDataDialogUi::operator=(GameCustomDataDialogUi&& other) noexcept {
    first_render = other.first_render;
    status = other.status;
    state = other.state;
    pending_send = std::move(other.pending_send);
    pending_list = std::move(other.pending_list);
    list_loaded = other.list_loaded;
    error = std::move(other.error);
    other.status = nullptr;
    other.state = nullptr;
    if (status && *status == Status::RUNNING) {
        Answer();
    }
    return *this;
}

void GameCustomDataDialogUi::Finish(Result result) {
    if (status && *status == Status::RUNNING) {
        if (state) {
            state->result = result;
        }
        LOG_INFO(Lib_GameCustomDataDialog, "finished: {}",
                 result == Result::OK ? "OK" : "USER_CANCELED");
        *status = Status::FINISHED;
    }
    status = nullptr;
    
}


void GameCustomDataDialogUi::StartSend() {
    NpHandler::GameCustomDataToSend item;
    if (state->user_editable) {
        item.to = state->selected_npids;
    } else {
        item.to = state->fixed_online_ids;
        for (const auto id : state->fixed_account_ids) {
            item.to.push_back(std::to_string(id));
        }
    }
    item.message = state->message.data();
    item.data_name = state->data_name;
    item.data_description = state->data_detail;
    item.localized_names = state->localized_names;
    item.localized_descriptions = state->localized_details;
    item.expire_minutes = std::max(state->expire_minutes, 0);
    item.platforms = state->platforms;
    item.is_url = state->mode == ORBIS_GAME_CUSTOM_DATA_DIALOG_MODE_SEND_URL;
    item.url = state->data_url;
    item.with_item_id = state->with_item_id;
    item.game_data = state->game_data;
    item.thumbnail = state->thumbnail_bytes;

    LOG_INFO(Lib_GameCustomDataDialog, "player pressed Send: '{}' to {}", item.data_name,
             Join(item.to));
    LOG_INFO(Lib_GameCustomDataDialog, "  final message: {:?}", item.message);

    error.clear();
    auto pending = std::make_shared<PendingSend>();
    pending_send = pending;
    const s32 user_id = state->user_id;
    std::thread([pending, user_id, item = std::move(item)]() {
        pending->result = NpHandler::GetInstance().SendGameCustomData(user_id, item);
        pending->done.store(true, std::memory_order_release);
    }).detach();
}

void GameCustomDataDialogUi::FinishSend() {
    const auto pending = std::move(pending_send);
    if (!pending->result.ok) {
        error = "Couldn't send: " + pending->result.message;
        return;
    }
    if (state->user_editable) {
        state->sent_online_ids = state->selected_npids;
    } else {
        state->sent_online_ids = state->fixed_online_ids;
        state->sent_account_ids = state->fixed_account_ids;
    }
    Finish(Result::OK);
}

void GameCustomDataDialogUi::StartList() {
    error.clear();
    auto pending = std::make_shared<PendingList>();
    pending_list = pending;
    const s32 user_id = state->user_id;
    std::thread([pending, user_id]() {
        pending->result =
            NpHandler::GetInstance().ListReceivedGameCustomData(user_id, {}, pending->items);
        pending->done.store(true, std::memory_order_release);
    }).detach();
}

void GameCustomDataDialogUi::FinishList() {
    const auto pending = std::move(pending_list);
    list_loaded = true;
    state->received.clear();
    state->selected = -1;
    if (!pending->result.ok) {
        error = "Couldn't get game data: " + pending->result.message;
        return;
    }
    const std::string now = NowRfc3339();
    for (auto& data : pending->items) {
        DialogState::ReceivedItem item;
        item.expired = !data.expired_date.empty() && data.expired_date <= now;
        item.data = std::move(data);
        state->received.push_back(std::move(item));
    }
    if (!state->received.empty()) {
        state->selected = 0;
    }
}

void GameCustomDataDialogUi::Answer() {
    if (status && (*status == Status::RUNNING)) {
        Finish(Result::USER_CANCELED);
    }
}

}
