
#include <array>
#include <atomic>
#include <cinttypes>
#include <cmath>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "core/libraries/np/np_error.h"
#include "core/libraries/np/np_handler/np_handler.h"
#include "np_profile_dialog_ui.h"

using namespace Libraries::CommonDialog;

namespace Libraries::Np::NpProfileDialog {


static constexpr float CARD_WIDTH = 480.0f;
static constexpr float CARD_HEIGHT = 350.0f;
static constexpr float HEADER_HEIGHT = 44.0f;
static constexpr float FOOTER_HEIGHT = 56.0f;
static constexpr float AVATAR_RADIUS = 44.0f;
static constexpr float AVATAR_REL_X = CARD_WIDTH * 0.5f;
static constexpr float AVATAR_REL_Y = HEADER_HEIGHT + AVATAR_RADIUS + 16.0f;
static constexpr float FADE_SPEED = 8.0f;

using NpHandler = Libraries::Np::NpHandler;

struct ReportItem {
    s32 bit;
    const char* label;
    const char* name;
};
static constexpr std::array<ReportItem, 4> REPORT_ITEMS = {{
    {ORBIS_NP_PROFILE_DIALOG_MENU_GRIEF_REPORT_ITEM_ONLINE_ID, "Online ID", "onlineId"},
    {ORBIS_NP_PROFILE_DIALOG_MENU_GRIEF_REPORT_ITEM_NAME, "Name", "name"},
    {ORBIS_NP_PROFILE_DIALOG_MENU_GRIEF_REPORT_ITEM_PICTURE, "Picture", "picture"},
    {ORBIS_NP_PROFILE_DIALOG_MENU_GRIEF_REPORT_ITEM_ABOUT_ME, "About Me", "aboutMe"},
}};

struct ProfileFetch {
    std::mutex mutex;
    NpHandler::ProfileCard card;
    std::atomic<bool> done{false};
};
struct ReportTask {
    std::atomic<int> state{0};
};

struct DialogRuntime {
    std::shared_ptr<ProfileFetch> fetch;
    bool loaded{false};
    NpHandler::ProfileCard card;

    bool action_done{false};
    std::string message;
    bool message_bad{false};

    std::array<bool, REPORT_ITEMS.size()> report_picked{};
    std::shared_ptr<ReportTask> report;
};

static bool ProfileHasItem(const NpHandler::ProfileCard& card, s32 bit) {
    switch (bit) {
    case ORBIS_NP_PROFILE_DIALOG_MENU_GRIEF_REPORT_ITEM_ONLINE_ID:
        return true;
    case ORBIS_NP_PROFILE_DIALOG_MENU_GRIEF_REPORT_ITEM_PICTURE:
        return card.custom_picture;
    default:
        return false;
    }
}

static const char* RelationLabel(const std::string& relation) {
    if (relation == "me")
        return "This is you";
    if (relation == "friend")
        return "Friend";
    if (relation == "requesting friend")
        return "Friend request sent";
    if (relation == "requested friend")
        return "Sent you a friend request";
    if (relation == "blocked")
        return "Blocked";
    if (relation == "friend of friends")
        return "Friend of a friend";
    return "";
}

static const char* GetModeTitle(OrbisNpProfileDialogMode mode) {
    switch (mode) {
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_NORMAL:
        return "Profile";
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_FRIEND_REQUEST:
        return "Friend Request";
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_ADD_TO_BLOCK_LIST:
        return "Block List";
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_GRIEF_REPORT:
        return "Report";
    default:
        return "Profile";
    }
}

static const char* GetModeSubtitle(OrbisNpProfileDialogMode mode) {
    switch (mode) {
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_NORMAL:
        return "Player Profile";
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_FRIEND_REQUEST:
        return "Send Friend Request";
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_ADD_TO_BLOCK_LIST:
        return "Add to Block List";
    case OrbisNpProfileDialogMode::ORBIS_NP_PROFILE_DIALOG_MODE_GRIEF_REPORT:
        return "Report Player";
    default:
        return "Player Profile";
    }
}

NpProfileDialogUi::NpProfileDialogUi(NpProfileDialogState* state, Status* status,
                                     OrbisNpProfileDialogResult* result)
    : state(state), status(status), result(result) {
    if (status && *status == Status::RUNNING) {
        open_alpha = 0.0f;
        Answer();
    }
}

NpProfileDialogUi::~NpProfileDialogUi() {
    Finish(Result::USER_CANCELED);
}

NpProfileDialogUi::NpProfileDialogUi(NpProfileDialogUi&& other) noexcept
    : state(other.state), status(other.status), result(other.result),
      open_alpha(other.open_alpha), rt(std::move(other.rt)) {
    other.state = nullptr;
    other.status = nullptr;
    other.result = nullptr;
    other.open_alpha = 0.0f;
}

NpProfileDialogUi& NpProfileDialogUi::operator=(NpProfileDialogUi other) {
    using std::swap;
    swap(state, other.state);
    swap(status, other.status);
    swap(result, other.result);
    swap(open_alpha, other.open_alpha);
    swap(rt, other.rt);
    if (status && *status == Status::RUNNING) {
        open_alpha = 0.0f;
        Answer();
    }
    return *this;
}

void NpProfileDialogUi::Finish(Result user_action) {
    if (result) {
        result->result = 0;
        result->userAction = user_action;
    }
    if (status) {
        *status = Status::FINISHED;
    }
    state = nullptr;
    status = nullptr;
    result = nullptr;
    
}

void NpProfileDialogUi::Answer() {
    if (status && (*status == Status::RUNNING)) {
        Finish(Result::USER_CANCELED);
    }
}

}
