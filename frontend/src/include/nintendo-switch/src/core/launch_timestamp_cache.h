
#pragma once

#include "common/common_types.h"

namespace Core::LaunchTimestampCache {

void SaveLaunchTimestamp(u64 title_id);
s64 GetLaunchTimestamp(u64 title_id);
u64 GetLaunchCount(u64 title_id);

}
