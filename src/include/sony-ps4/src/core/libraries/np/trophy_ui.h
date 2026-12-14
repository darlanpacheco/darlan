
#pragma once

#include <filesystem>
#include <span>
#include <string>
#include <string_view>


namespace Libraries::Np::NpTrophy {

struct TrophyInfo {
    std::filesystem::path trophy_icon_path;
    std::string title;
    std::string trophy_name;
    std::string_view trophy_type;
};

bool IsTrophyShowing();
void ShowNextQueuedTrophy();

void AddTrophyToQueue(const std::filesystem::path& trophyIconPath, const std::string& trophyName,
                      const std::string_view& rarity);

};
