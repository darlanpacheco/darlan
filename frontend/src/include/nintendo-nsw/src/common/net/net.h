
#pragma once

#include <optional>
#include <string>
#include <vector>

namespace Common::Net {

struct Asset {
    std::string name;
    std::size_t size;
    std::optional<std::string> digest;
    std::string created_at;
    std::string browser_download_url;
};

struct NamedAsset {
    std::string name;
    Asset asset;
};

struct Release {
    std::string tag_name;
    std::string name;
    std::string body;
    std::string html_url;
    std::optional<std::string> published_at;

    std::vector<Asset> assets;
};

std::vector<Release> GetReleasesFromJson(const std::string& body);

std::vector<NamedAsset> GetPlatformAssets(const Release &r);

std::optional<std::string> MakeRequest(const std::string &url);
std::optional<std::string> MakeRequest(const std::string_view url);

bool HeadRequest(const std::string &url);

std::vector<Release> GetReleases();

std::optional<std::string> GetReleasesBody();

std::optional<Release> GetLatestRelease();

}
