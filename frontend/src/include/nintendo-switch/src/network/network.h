
#pragma once

#include <memory>
#include "network/room.h"
#include "network/room_member.h"

namespace Network {

bool Init();

std::weak_ptr<Room> GetRoom();

std::weak_ptr<RoomMember> GetRoomMember();

void Shutdown();

}
