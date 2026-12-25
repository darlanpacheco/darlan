

#pragma once

#include <memory>
#include <utility>

#include "common/common_types.h"
#include "common/frontend/framebuffer_layout.h"

namespace Core::Frontend {

class GraphicsContext;

enum class WindowSystemType {
    Headless,
    Windows,
    X11,
    Wayland,
    Cocoa,
    Android,
    Xcb,
};

class EmuWindow {
public:
    struct WindowConfig {
        bool fullscreen = false;
        int res_width = 0;
        int res_height = 0;
        std::pair<u32, u32> min_client_area_size;
    };

    struct WindowSystemInfo {
        WindowSystemType type = WindowSystemType::Headless;

        void* display_connection = nullptr;

        void* render_surface = nullptr;

        float render_surface_scale = 1.0f;
    };

    virtual void OnFrameDisplayed() {}

    virtual std::unique_ptr<GraphicsContext> CreateSharedContext() const = 0;

    virtual bool IsShown() const = 0;

    const WindowConfig& GetActiveConfig() const {
        return active_config;
    }

    bool StrictContextRequired() const {
        return strict_context_required;
    }

    void SetConfig(const WindowConfig& val) {
        config = val;
    }

    const WindowSystemInfo& GetWindowInfo() const {
        return window_info;
    }

    const Layout::FramebufferLayout& GetFramebufferLayout() const {
        return framebuffer_layout;
    }

    void UpdateCurrentFramebufferLayout(u32 width, u32 height);

protected:
    explicit EmuWindow();
    virtual ~EmuWindow();

    void ProcessConfigurationChanges() {

        if (config.min_client_area_size != active_config.min_client_area_size) {
            OnMinimalClientAreaChangeRequest(config.min_client_area_size);
            config.min_client_area_size = active_config.min_client_area_size;
        }
    }

    void NotifyFramebufferLayoutChanged(const Layout::FramebufferLayout& layout) {
        framebuffer_layout = layout;
    }

    void NotifyClientAreaSizeChanged(std::pair<u32, u32> size) {
        client_area_width = size.first;
        client_area_height = size.second;
    }

    std::pair<f32, f32> MapToTouchScreen(u32 framebuffer_x, u32 framebuffer_y) const;

    std::pair<u32, u32> ClipToTouchScreen(u32 new_x, u32 new_y) const;

    WindowSystemInfo window_info;

    bool strict_context_required = false;

private:
    virtual void OnMinimalClientAreaChangeRequest(std::pair<u32, u32>) {
    }

    Layout::FramebufferLayout framebuffer_layout;

    u32 client_area_width;
    u32 client_area_height;

    WindowConfig config;
    WindowConfig active_config;
};

}
