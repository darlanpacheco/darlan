#include <map>
#include "common/common_types.h"
#include "core/launch_timestamp_cache.h"

namespace Core::LaunchTimestampCache {

namespace {
struct Entry {
    s64 timestamp{};
    u64 count{};
};
std::map<u64, Entry> entries;
} // namespace

void SaveLaunchTimestamp(u64 title_id) {
    Entry& entry = entries[title_id];
    entry.timestamp = entry.timestamp + 1;
    entry.count = entry.count + 1;
}

s64 GetLaunchTimestamp(u64 title_id) {
    const auto found = entries.find(title_id);
    return found == entries.end() ? 0 : found->second.timestamp;
}

u64 GetLaunchCount(u64 title_id) {
    const auto found = entries.find(title_id);
    return found == entries.end() ? 0 : found->second.count;
}

} // namespace Core::LaunchTimestampCache
