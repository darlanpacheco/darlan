

#pragma once

#include <filesystem>
#include <vector>

#include "common/fs/fs_util.h"

namespace Common::FS {

enum class EdenPath {
    EdenDir,
    AmiiboDir,
    CacheDir,
    ConfigDir,
    CrashDumpsDir,
    DumpDir,
    KeysDir,
    LoadDir,
    LogDir,
    LosslessDir,
    NANDDir,
    PlayTimeDir,
    PostPresetDir,
    PostShaderDir,
    SaveDir,
    ScreenshotsDir,
    SDMCDir,
    ShaderDir,
    TASDir,
    IconsDir,
};

enum EmuPath {
    CitronDir,
    CitronConfigDir,
    CitronCacheDir,

    SudachiDir,
    SudachiConfigDir,
    SudachiCacheDir,

    YuzuDir,
    YuzuConfigDir,
    YuzuCacheDir,

    SuyuDir,
    SuyuConfigDir,
    SuyuCacheDir,

    RyujinxDir,
};

[[nodiscard]] bool ValidatePath(const std::filesystem::path& path);


[[nodiscard]] std::filesystem::path ConcatPath(const std::filesystem::path& first,
                                               const std::filesystem::path& second);


[[nodiscard]] std::filesystem::path ConcatPathSafe(const std::filesystem::path& base,
                                                   const std::filesystem::path& offset);


[[nodiscard]] bool IsPathSandboxed(const std::filesystem::path& base,
                                   const std::filesystem::path& path);


[[nodiscard]] bool IsDirSeparator(char character);

[[nodiscard]] bool IsDirSeparator(char8_t character);

[[nodiscard]] std::filesystem::path RemoveTrailingSeparators(const std::filesystem::path& path);


void SetAppDirectory(const std::string& app_directory);

[[nodiscard]] const std::filesystem::path& GetEdenPath(EdenPath eden_path);

[[nodiscard]] const std::filesystem::path& GetLegacyPath(EmuPath legacy_path);

[[nodiscard]] std::string GetEdenPathString(EdenPath eden_path);

[[nodiscard]] std::string GetLegacyPathString(EmuPath legacy_path);

void SetEdenPath(EdenPath eden_path, const std::filesystem::path& new_path);

void CreateEdenPaths();



[[nodiscard]] std::filesystem::path GetHomeDirectory();

[[nodiscard]] std::filesystem::path GetDataDirectory(const std::string& env_name);




[[nodiscard]] std::string_view RemoveTrailingSlash(std::string_view path);

enum class DirectorySeparator {
    ForwardSlash,
    BackwardSlash,
    PlatformDefault,
};

[[nodiscard]] std::vector<std::string_view> SplitPathComponents(std::string_view filename);

[[nodiscard]] std::vector<std::string> SplitPathComponentsCopy(std::string_view filename);

[[nodiscard]] std::string SanitizePath(
    std::string_view path,
    DirectorySeparator directory_separator = DirectorySeparator::ForwardSlash);

[[nodiscard]] std::string GetParentPath(std::string_view path);

[[nodiscard]] std::string_view GetPathWithoutTop(std::string_view path);

[[nodiscard]] inline std::string_view GetFilename(const std::string_view path) noexcept {
    if (auto const name_index = path.find_last_of("\\/"); name_index != std::string_view::npos)
        return path.substr(name_index + 1);
    return {};
}

[[nodiscard]] inline std::string_view GetExtensionFromFilename(const std::string_view name) noexcept {
    if (auto const index = name.rfind('.'); index != std::string_view::npos)
        return name.substr(index + 1);
    return {};
}

}
