
#pragma once

#include <filesystem>
#include <string>
#include "common/types.h"

namespace VideoCore {

void LoadRenderDoc();

void StartCapture();

void EndCapture();

void TriggerCapture();

void SetOutputDir(const std::filesystem::path& path, const std::string& prefix);

bool IsRenderDocLoaded();

enum class ScreenshotRequest : u32 {
    None = 0,
    GameOnly = 1,
    WithOverlays = 2,
};

struct ScreenshotRequests {
    u32 game_only_count{};
    u32 with_overlays_count{};
};

void RequestScreenshot(ScreenshotRequest request);

u32 ConsumeGameOnlyScreenshotRequests();

u32 ConsumeWithOverlaysScreenshotRequests();

ScreenshotRequests ConsumeScreenshotRequests();

}
