
#pragma once

#include "common/types.h"

namespace Libraries {
struct HleModuleDefinition;
}

namespace Libraries::MusicPlayerService {

constexpr s32 ORBIS_MUSIC_PLAYER_SERVICE_ERROR_NOT_INITIALIZED = static_cast<s32>(0x812f0001);
constexpr s32 ORBIS_MUSIC_PLAYER_SERVICE_ERROR_ALREADY_INITIALIZED = static_cast<s32>(0x812f0002);
constexpr s32 ORBIS_MUSIC_PLAYER_SERVICE_ERROR_INVALID_ARGUMENT = static_cast<s32>(0x812f0004);
constexpr s32 ORBIS_MUSIC_PLAYER_SERVICE_ERROR_TOO_MANY_ENTRY = static_cast<s32>(0x812f0101);
constexpr s32 ORBIS_MUSIC_PLAYER_SERVICE_ERROR_NOT_EXIST = static_cast<s32>(0x812f0102);
constexpr s32 ORBIS_MUSIC_PLAYER_SERVICE_ERROR_NO_EVENT = static_cast<s32>(0x812f010a);

struct OrbisMusicPlayerPlayStatusExtension {
    u64 size;
    u32 error_code;
    u32 play_state;
    u64 total_duration_s;
    u64 current_time_s;
    u32 tracklist_id;
    u32 track_index;
    u32 play_index;
    u32 total_track_count;
    u32 volume;
    u32 repeat_mode;
    u32 shuffle_mode;
    u32 can_skip_next;
    u32 can_skip_previous;
    u32 is_loading;
};
static_assert(sizeof(OrbisMusicPlayerPlayStatusExtension) == 0x48);

struct SceMusicPlayerServicePlayStatus {
    u32 result;
    u32 play_status;
    u32 track_index;
    u32 tracklist_id;
    u64 playback_time;
    u32 shuffle;
    u32 repeat;
};
static_assert(sizeof(SceMusicPlayerServicePlayStatus) == 0x20);

struct OrbisMusicPlayerUsbDeviceInfo {
    u32 device_id;
    char serial_number[256];
    u8 pad0[4];
    u64 serial_number_len;
};
static_assert(offsetof(OrbisMusicPlayerUsbDeviceInfo, serial_number) == 0x04);
static_assert(offsetof(OrbisMusicPlayerUsbDeviceInfo, serial_number_len) == 0x108);
static_assert(sizeof(OrbisMusicPlayerUsbDeviceInfo) == 0x110);

void RegisterLib(HleModuleDefinition& module);

bool IsBgmPlaying();

}
