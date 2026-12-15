// SPDX-FileCopyrightText: Copyright 2026 shadPS4 Emulator Project
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

namespace ImGui::Platform {

// The platform side of ImGui when the frontend owns the window: the size of the picture, the
// time and the pad of the first user (menus move with it).
void Init(int width, int height);
void Shutdown();
void NewFrame(bool is_reusing);
void OnResize(int width, int height);

} // namespace ImGui::Platform
