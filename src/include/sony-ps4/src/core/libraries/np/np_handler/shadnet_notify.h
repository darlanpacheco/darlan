#pragma once

#include <string>
#include <utility>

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
