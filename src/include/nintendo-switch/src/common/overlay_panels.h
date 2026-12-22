
#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <mutex>
#include <vector>

#include "common/common_types.h"

namespace Common {

enum class OverlayAnchor {
    TopLeft,
    BottomLeft,
    TopRight,
};

struct OverlayPanel {
    std::mutex mutex;
    std::vector<u8> pixels;
    u32 width = 0;
    u32 height = 0;
    bool enabled = false;
    u64 version = 0;
    OverlayAnchor anchor = OverlayAnchor::TopLeft;
    float drop = 0.0f;
};

enum class OverlayPanelId : std::size_t {
    Players,
    Hints,
    Cheats,
    Count,
};

inline constexpr std::size_t OverlayPanelCount = static_cast<std::size_t>(OverlayPanelId::Count);

[[nodiscard]] inline std::array<OverlayPanel, OverlayPanelCount>& GetOverlayPanels() {
    static std::array<OverlayPanel, OverlayPanelCount> panels;
    static const bool placed = [] {
        panels[static_cast<std::size_t>(OverlayPanelId::Hints)].anchor =
            OverlayAnchor::BottomLeft;
        panels[static_cast<std::size_t>(OverlayPanelId::Cheats)].anchor =
            OverlayAnchor::TopRight;
        return true;
    }();
    (void)placed;
    return panels;
}

[[nodiscard]] inline OverlayPanel& GetOverlayPanel(OverlayPanelId id) {
    return GetOverlayPanels()[static_cast<std::size_t>(id)];
}

struct OverlayRect {
    float x;
    float y;
    float width;
    float height;
};

[[nodiscard]] inline OverlayRect PlaceOverlayPanel(const OverlayPanel& panel, float left,
                                                   float top, float right, float bottom) {
    constexpr float margin = 4.0f;
    const float width = static_cast<float>(panel.width);
    const float height = static_cast<float>(panel.height);
    const float x = panel.anchor == OverlayAnchor::TopRight ? right - width - margin
                                                            : left + margin;
    const float y = panel.anchor == OverlayAnchor::BottomLeft
                        ? bottom - height - margin
                        : top + margin + (bottom - top) * panel.drop;
    return {std::floor(x), std::floor(y), width, height};
}

[[nodiscard]] inline float OverlayRoomTopLeft(float screen_width) {
    constexpr float margin = 4.0f;
    constexpr float apart = 8.0f;
    float right_taken = 0.0f;
    for (auto& panel : GetOverlayPanels()) {
        std::scoped_lock lock{panel.mutex};
        if (panel.enabled && panel.anchor == OverlayAnchor::TopRight) {
            right_taken = (std::max)(right_taken, static_cast<float>(panel.width) + margin + apart);
        }
    }
    return screen_width - margin - right_taken;
}

}
