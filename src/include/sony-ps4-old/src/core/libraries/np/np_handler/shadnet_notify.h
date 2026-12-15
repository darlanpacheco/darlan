#pragma once

#include <string>
#include <utility>

#include "common/types.h"

namespace ShadNetNotify {

enum class Kind {
    FriendRequest,
    FriendNew,
    FriendLost,
    Online,
    Info,
    Warning,
};

inline void Push(Kind, std::string, bool = true) {}

}

namespace InvitationPrompt {

inline void Push(s32, std::string, std::string, std::string) {}

inline void Dismiss(const std::string&) {}

}
