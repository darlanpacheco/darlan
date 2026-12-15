// SPDX-FileCopyrightText: Copyright 2026 shadPS4 Emulator Project
// SPDX-License-Identifier: GPL-2.0-or-later

#include <algorithm>
#include <array>
#include <atomic>
#include <deque>
#include <memory>
#include <mutex>
#include <vector>
#include "core/emulator_settings.h"
#include "core/libraries/ime/ime.h"
#include "core/libraries/ime/ime_composition.h"
#include "core/libraries/ime/ime_imports.h"
#include "core/libraries/ime/ime_kb_layout.h"
#include "core/libraries/ime/ime_keyboard.h"
#include "core/user_settings.h"

// The frontend sends no keyboard: the keyboard API of the IME opens and answers, but no
// device is listed and no key reaches the guest.

namespace Libraries::Ime {

extern const RtcImports* g_rtc;

namespace {

struct KeyboardClient {
    s32 user_id;
    OrbisImeKeyboardParam param;
    u32 mode = 0;
    std::deque<OrbisImeEvent> events;
    std::atomic<bool> event_overflow = false;

    void QueueEvent(const OrbisImeEvent& event) {
        if (events.size() >= 4096) {
            event_overflow = true;
            return;
        }
        events.push_back(event);
    }
};

std::shared_ptr<KeyboardClient> keyboard_client;
std::mutex input_mutex;
std::atomic<bool> ime_active = false;

ImeKbVariant KeyboardVariant() {
    const auto profiles = GetImeKeyboardLanguageProfiles();
    const auto language = EmulatorSettings.GetConsoleLanguage();
    const auto profile =
        std::ranges::find(profiles, language, &ImeKbLanguageProfile::console_language);
    return profile == profiles.end() ? ImeKbVariant::English_US : profile->variant;
}

OrbisImeKeyboardType KeyboardType(ImeKbVariant variant) {
    constexpr std::array types{
        OrbisImeKeyboardType::ENGLISH_US,
        OrbisImeKeyboardType::ENGLISH_US,
        OrbisImeKeyboardType::ENGLISH_GB,
        OrbisImeKeyboardType::POLISH,
        OrbisImeKeyboardType::SPANISH,
        OrbisImeKeyboardType::GERMAN,
        OrbisImeKeyboardType::SPANISH_LA,
        OrbisImeKeyboardType::DUTCH,
        OrbisImeKeyboardType::DANISH,
        OrbisImeKeyboardType::RUSSIAN,
        OrbisImeKeyboardType::SWEDISH,
        OrbisImeKeyboardType::FINNISH,
        OrbisImeKeyboardType::FRENCH_CA,
        OrbisImeKeyboardType::FRENCH,
        OrbisImeKeyboardType::ITALIAN,
        OrbisImeKeyboardType::NORWEGIAN,
        OrbisImeKeyboardType::PORTUGUESE_PT,
        OrbisImeKeyboardType::PORTUGUESE_BR,
        OrbisImeKeyboardType::TURKISH,
        OrbisImeKeyboardType::JAPANESE_ROMAN,
        OrbisImeKeyboardType::JAPANESE_KANA,
        OrbisImeKeyboardType::KOREAN,
        OrbisImeKeyboardType::SM_CHINESE,
        OrbisImeKeyboardType::TR_CHINESE_PY_HK,
        OrbisImeKeyboardType::TR_CHINESE_PY_TW,
        OrbisImeKeyboardType::TR_CHINESE_ZY,
        OrbisImeKeyboardType::TR_CHINESE_CG,
        OrbisImeKeyboardType::ARABIC_AR,
        OrbisImeKeyboardType::THAI,
        OrbisImeKeyboardType::CZECH,
        OrbisImeKeyboardType::GREEK,
        OrbisImeKeyboardType::HUNGARIAN,
        OrbisImeKeyboardType::INDONESIAN,
        OrbisImeKeyboardType::ROMANIAN,
        OrbisImeKeyboardType::VIETNAMESE,
        OrbisImeKeyboardType::UKRAINIAN,
    };
    static_assert(types.size() == static_cast<std::size_t>(ImeKbVariant::Ukrainian) + 1);
    const auto index = static_cast<std::size_t>(variant);
    return index < types.size() ? types[index] : OrbisImeKeyboardType::ENGLISH_US;
}

OrbisImeKeyboardType KeyboardType() {
    return KeyboardType(KeyboardVariant());
}

bool ValidUser(s32 user_id) {
    s32 sdk = 0;
    Libkernel()->sceKernelGetCompiledSdkVersion(&sdk);
    if (user_id == 0xfe || (sdk < 0x1500000 && (user_id == -1 || user_id == 0xff))) {
        return true;
    }
    return IsRegisteredImeUser(user_id);
}

std::vector<u32> KeyboardResources() {
    return {};
}

} // namespace

void DiscardImeKeyboardContexts() {}

std::optional<ImeKeyboardContext> TakeImeKeyboardContext(u32) {
    return std::nullopt;
}

std::optional<ImeKeyboardContext> GetImeExternalKeyboardContext(bool) {
    return std::nullopt;
}

void SetImeKeyboardCompositionState(bool, bool) {}

void QueueImeOskKey(ImeKbKeyAction, const char*, ImeKbVariant, bool, bool, bool) {}

void InitializeImeKeyboard() {}

bool IsImeKeyboardActive() {
    return ime_active;
}

void ConfigureImeKeyboard(bool active, s32, const OrbisImeParamExtended*) {
    ime_active = active;
}

bool HasImeKeyboardHandler(OrbisImeEventHandler handler) {
    std::scoped_lock api_lock(GetImeMutex());
    return keyboard_client && keyboard_client->param.handler == handler;
}

Error DispatchImeKeyboard(OrbisImeEventHandler handler, const RtcImports*) {
    std::scoped_lock api_lock(GetImeMutex());
    std::shared_ptr<KeyboardClient> client = keyboard_client;
    bool overflow = false;
    if (client && client->param.handler == handler) {
        overflow = client->event_overflow.exchange(false);
    }
    while (client && keyboard_client == client && client->param.handler == handler &&
           !client->events.empty()) {
        const auto event = client->events.front();
        client->events.pop_front();
        client->param.handler(client->param.arg, &event);
    }
    return overflow ? Error::EVENT_OVERFLOW : Error::OK;
}

Error PS4_SYSV_ABI sceImeKeyboardOpen(s32 user_id, const OrbisImeKeyboardParam* param) {
    std::scoped_lock api_lock(GetImeMutex());
    if (!param) {
        return Error::INVALID_ADDRESS;
    }
    if (!param->handler) {
        return Error::INVALID_HANDLER;
    }
    if (keyboard_client) {
        return Error::BUSY;
    }
    if (!ValidUser(user_id)) {
        return Error::INVALID_USER_ID;
    }
    s32 sdk = 0;
    Libkernel()->sceKernelGetCompiledSdkVersion(&sdk);
    const u32 allowed = 0xfU | (sdk > 0x24fffff ? 0x10U : 0U) | (sdk > 0x34fffff ? 0x20U : 0U);
    if ((static_cast<u32>(param->option) & ~allowed) != 0) {
        return Error::INVALID_OPTION;
    }
    if (std::ranges::any_of(param->reserved1, [](auto value) { return value != 0; }) ||
        std::ranges::any_of(param->reserved2, [](auto value) { return value != 0; })) {
        return Error::INVALID_RESERVED;
    }
    auto client = std::make_shared<KeyboardClient>();
    client->user_id = user_id;
    client->param = *param;
    OrbisImeEvent event{};
    event.id = OrbisImeEventId::KeyboardOpen;
    event.param.resource_id_array.user_id = user_id;
    const auto resources = KeyboardResources();
    std::copy(resources.begin(), resources.end(), event.param.resource_id_array.resource_id);
    client->QueueEvent(event);
    std::scoped_lock lock(input_mutex);
    keyboard_client = std::move(client);
    return Error::OK;
}

Error PS4_SYSV_ABI sceImeKeyboardClose(s32 user_id) {
    std::scoped_lock api_lock(GetImeMutex());
    if (!keyboard_client) {
        return Error::NOT_OPENED;
    }
    if (keyboard_client->user_id != user_id) {
        return Error::INVALID_USER_ID;
    }
    std::scoped_lock lock(input_mutex);
    keyboard_client.reset();
    return Error::OK;
}

int PS4_SYSV_ABI sceImeKeyboardGetInfo(u32 resource_id, OrbisImeKeyboardInfo* info) {
    std::scoped_lock api_lock(GetImeMutex());
    if (!keyboard_client) {
        return static_cast<int>(Error::NOT_OPENED);
    }
    if (!info) {
        return static_cast<int>(Error::INVALID_ADDRESS);
    }
    const auto resources = KeyboardResources();
    if (std::ranges::find(resources, resource_id) == resources.end()) {
        return static_cast<int>(Error::NO_RESOURCE_ID);
    }
    *info = {};
    info->user_id = keyboard_client->user_id;
    info->device = OrbisImeKeyboardDeviceType::Keyboard;
    info->type = KeyboardType();
    info->repeat_delay = 500;
    info->repeat_rate = 30;
    info->status = OrbisImeKeyboardStatus::Connected;
    return static_cast<int>(Error::OK);
}

Error PS4_SYSV_ABI sceImeKeyboardGetResourceId(s32 user_id,
                                               OrbisImeKeyboardResourceIdArray* resources) {
    std::scoped_lock api_lock(GetImeMutex());
    if (!keyboard_client) {
        return Error::NOT_OPENED;
    }
    if (!resources) {
        return Error::INVALID_ADDRESS;
    }
    if (!ValidUser(user_id) || (keyboard_client->user_id != user_id &&
                                keyboard_client->user_id != 0xfe && user_id != 0xfe)) {
        return Error::INVALID_USER_ID;
    }
    *resources = {};
    resources->user_id = user_id;
    const auto ids = KeyboardResources();
    std::copy(ids.begin(), ids.end(), resources->resource_id);
    return Error::OK;
}

int PS4_SYSV_ABI sceImeKeyboardSetMode(s32 user_id, u32 mode) {
    std::scoped_lock api_lock(GetImeMutex());
    if (!keyboard_client) {
        return static_cast<int>(Error::NOT_OPENED);
    }
    s32 sdk = 0;
    Libkernel()->sceKernelGetCompiledSdkVersion(&sdk);
    const u32 allowed_mode = sdk < 0x02000000 ? 0x1fU : 0x7fU;
    if ((mode & ~allowed_mode) != 0) {
        return static_cast<int>(Error::INVALID_MODE);
    }
    if (keyboard_client->user_id != user_id) {
        return static_cast<int>(Error::INVALID_USER_ID);
    }
    keyboard_client->mode = mode;
    return static_cast<int>(Error::OK);
}

int PS4_SYSV_ABI sceImeKeyboardUpdate(OrbisImeEventHandler handler) {
    std::scoped_lock api_lock(GetImeMutex());
    if (!HasImeKeyboardHandler(handler)) {
        return static_cast<int>(Error::NOT_OPENED);
    }
    return static_cast<int>(DispatchImeKeyboard(handler, g_rtc));
}

} // namespace Libraries::Ime
