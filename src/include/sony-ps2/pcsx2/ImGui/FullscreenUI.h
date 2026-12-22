
#pragma once

#include "common/Pcsx2Defs.h"
#include "common/ProgressCallback.h"
#include "common/SmallString.h"

#include <ctime>
#include <string>
#include <memory>
#include <optional>

struct Pcsx2Config;

namespace FullscreenUI
{
	bool Initialize();
	bool IsInitialized();
	void ReloadSvgResources();
	bool HasActiveWindow();
	float GetBackgroundBlurScale();
	void CheckForConfigChanges(const Pcsx2Config& old_config);
	void OnVMStarted();
	void OnVMDestroyed();
	void OnVMResumed();
	void GameChanged(std::string title, std::string path, std::string serial, u32 disc_crc, u32 crc);
	void OpenPauseMenu();
	bool OpenAchievementsWindow();
	bool OpenLeaderboardsWindow();
	void ReportStateLoadError(const std::string& message, std::optional<s32> slot, bool backup);
	void ReportStateSaveError(const std::string& message, std::optional<s32> slot);

	bool IsAchievementsWindowOpen();
	bool IsLeaderboardsWindowOpen();
	void ReturnToPreviousWindow();
	void ReturnToMainWindow();
	void SetStandardSelectionFooterText(bool back_instead_of_cancel);
	void LocaleChanged();
	void GamepadLayoutChanged();
	void AppearanceSettingsChanged();
	void GameListFavoriteChanged();

	void Shutdown(bool clear_state);
	void Render();
	void InvalidateCoverCache();
	TinyString TimeToPrintableString(time_t t);
	
	bool CreateHardDriveWithProgress(const std::string& filePath, int sizeInGB, bool use48BitLBA = true);
	void CancelAllHddOperations();
}

namespace Host
{
	void RequestExitApplication(bool allow_confirm);

	void RequestExitBigPicture();

	void OnCoverDownloaderOpenRequested();
	void OnCreateMemoryCardOpenRequested();

	bool LocaleCircleConfirm();
}
