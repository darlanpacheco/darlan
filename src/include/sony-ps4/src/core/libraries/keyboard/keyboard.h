
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::Keyboard {


static constexpr s32 ORBIS_KEYBOARD_ERROR_INVALID_ARG = 0x80DA0001;
static constexpr s32 ORBIS_KEYBOARD_ERROR_INVALID_PORT = 0x80DA0002;
static constexpr s32 ORBIS_KEYBOARD_ERROR_INVALID_HANDLE = 0x80DA0003;
static constexpr s32 ORBIS_KEYBOARD_ERROR_ALREADY_OPENED = 0x80DA0004;
static constexpr s32 ORBIS_KEYBOARD_ERROR_NOT_INITIALIZED = 0x80DA0005;
static constexpr s32 ORBIS_KEYBOARD_ERROR_FATAL = 0x80DA00FF;

struct OrbisKeyboardData {
    s64 timestamp;
    u8 padding[8];
    u32 unk1;
    u32 nkeys;
    u32 locks;
    u32 mods;
    u16 keycodes[32];
};

struct OrbisKeyboardKey2Char {
    s32 ok;
    s32 ok2;
    s32 keycode;
    char unk[8];
};

void RegisterLib(HleModuleDefinition& module);
}