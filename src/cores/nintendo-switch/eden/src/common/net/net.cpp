#include "common/net/net.h"

namespace Common::Net {

std::vector<Release> GetReleasesFromJson(const std::string&) {
    return {};
}

std::vector<NamedAsset> GetPlatformAssets(const Release&) {
    return {};
}

std::optional<std::string> MakeRequest(const std::string&) {
    return std::nullopt;
}

std::optional<std::string> MakeRequest(const std::string_view) {
    return std::nullopt;
}

bool HeadRequest(const std::string&) {
    return false;
}

std::vector<Release> GetReleases() {
    return {};
}

std::optional<std::string> GetReleasesBody() {
    return std::nullopt;
}

std::optional<Release> GetLatestRelease() {
    return std::nullopt;
}

} // namespace Common::Net
