

#include <cmath>

#include "common/assert.h"
#include "common/settings.h"
#include "common/settings_enums.h"
#include "common/frontend/framebuffer_layout.h"

namespace Layout {

static Common::Rectangle<u32> MaxRectangle(Common::Rectangle<u32> window_area, float screen_aspect_ratio) noexcept {
    const float scale = (std::min)(float(window_area.GetWidth()), float(window_area.GetHeight()) / screen_aspect_ratio);
    return Common::Rectangle<u32>{0, 0, u32(std::round(scale)), u32(std::round(scale * screen_aspect_ratio))};
}

FramebufferLayout DefaultFrameLayout(u32 width, u32 height) noexcept {
    ASSERT(width > 0 && height > 0);
    auto const window_aspect_ratio = float(height) / float(width);
    auto const emulation_aspect_ratio = EmulationAspectRatio(Settings::values.aspect_ratio.GetValue(), window_aspect_ratio);
    Common::Rectangle<u32> const screen_window_area{0, 0, width, height};
    auto screen = MaxRectangle(screen_window_area, emulation_aspect_ratio);
    if (window_aspect_ratio < emulation_aspect_ratio) {
        screen = screen.TranslateX((screen_window_area.GetWidth() - screen.GetWidth()) / 2);
    } else {
        screen = screen.TranslateY((height - screen.GetHeight()) / 2);
    }
    return FramebufferLayout{
        .width = width,
        .height = height,
        .screen = screen,
        .is_srgb = false,
    };
}

float EmulationAspectRatio(Settings::AspectRatio aspect, float window_aspect_ratio) noexcept {
    switch (aspect) {
    case Settings::AspectRatio::R16_9:
        return 9.0f / 16.0f;
    case Settings::AspectRatio::R4_3:
        return 3.0f / 4.0f;
    case Settings::AspectRatio::R21_9:
        return 9.0f / 21.0f;
    case Settings::AspectRatio::R16_10:
        return 10.0f / 16.0f;
    case Settings::AspectRatio::Stretch:
        return window_aspect_ratio;
    default:
        return float(ScreenUndocked::Height) / ScreenUndocked::Width;
    }
}

}
