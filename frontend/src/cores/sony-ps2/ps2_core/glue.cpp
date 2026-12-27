
#include <unordered_map>
#include <optional>
#include <atomic>
#include <chrono>
#include <csignal>
#include <cstdlib>
#include <condition_variable>
#include <future>
#include <mutex>
#include <thread>

#ifdef _WIN32
#include "common/RedtapeWindows.h"
#endif

#include "fmt/format.h"

#include "common/Assertions.h"
#include "common/CocoaTools.h"
#include "common/Console.h"
#include "common/FileSystem.h"
#include "common/MemorySettingsInterface.h"
#include "common/Path.h"
#include "common/ProgressCallback.h"
#include "common/SettingsWrapper.h"
#include "common/StringUtil.h"

#include "pcsx2/PrecompiledHeader.h"

#include "pcsx2/Achievements.h"
#include "pcsx2/CDVD/CDVD.h"
#include "pcsx2/GS.h"
#include "pcsx2/GS/Common/GSDevice.h"
#include "pcsx2/GS/GSPerfMon.h"
#include "pcsx2/GSDumpReplayer.h"
#include "pcsx2/GameList.h"
#include "pcsx2/Host.h"
#include "pcsx2/INISettingsInterface.h"
#include "pcsx2/ImGui/FullscreenUI.h"
#include "pcsx2/ImGui/ImGuiFullscreen.h"
#include "pcsx2/ImGui/ImGuiManager.h"
#include "pcsx2/Input/InputManager.h"
#include "pcsx2/MTGS.h"
#include "pcsx2/SIO/Pad/Pad.h"
#include "pcsx2/PerformanceMetrics.h"
#include "pcsx2/VMManager.h"
#include "pcsx2/SaveState.h"

#include "svnrev.h"

#if defined(__linux__)
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <sys/select.h>
#include <unistd.h>
#endif


static constexpr u32 WINDOW_WIDTH = 640;
static constexpr u32 WINDOW_HEIGHT = 480;

static MemorySettingsInterface s_settings_interface;

namespace GSRunner
{
	static bool InitializeConfig();
	static void SettingsOverride();
	static bool CreatePlatformWindow();
	static void DestroyPlatformWindow();
	static std::optional<WindowInfo> GetPlatformWindowInfo();
	static void PumpPlatformMessages(bool forever = false);
	static void StopPlatformMessagePump();
}

static u32 s_option_height = 0;

static float upscale_of(u32 height)
{
	return height == 0 ? 1.0f : static_cast<float>(height) / 448.0f;
}

static std::string frontend_directory()
{
	const char* home = std::getenv("HOME");
	return Path::Combine(Path::Combine(home ? home : ".", ".config"), "frontend");
}

bool GSRunner::InitializeConfig()
{
	const std::string cache = Path::Combine(Path::Combine(frontend_directory(), "cache"), "sony-ps2");
	FileSystem::EnsureDirectoryExists(cache.c_str(), true, nullptr);
	EmuFolders::AppRoot = cache;
	EmuFolders::Resources = Path::Combine(Path::Combine(frontend_directory(), "system"), "sony-ps2");
	EmuConfig.CustomDataPath = cache;
	if (!EmuFolders::SetDataDirectory(nullptr))
		return false;

	const char* error;
	if (!VMManager::PerformEarlyHardwareChecks(&error))
		return false;

	MemorySettingsInterface& si = s_settings_interface;
	Host::Internal::SetBaseSettingsLayer(&si);

	VMManager::SetDefaultSettings(si, true, true, true, true, true);
	si.SetStringValue("Folders", "Bios", cache.c_str());
	si.SetStringValue("Filenames", "BIOS", "bios.bin");

	VMManager::Internal::LoadStartupSettings();
	return true;
}

void GSRunner::SettingsOverride()
{
	s_settings_interface.SetIntValue("EmuCore/GS", "Renderer", static_cast<int>(GSRendererType::VK));
	s_settings_interface.SetIntValue("EmuCore/GS", "VsyncEnable", 0);
	s_settings_interface.SetFloatValue("EmuCore/GS", "upscale_multiplier", upscale_of(s_option_height));
	s_settings_interface.SetBoolValue("InputSources", "SDL", false);
	s_settings_interface.SetBoolValue("InputSources", "XInput", false);
	s_settings_interface.SetStringValue("SPU2/Output", "Backend", "Null");
	Pad::ClearPortBindings(s_settings_interface, 0);
	s_settings_interface.ClearSection("Hotkeys");
	s_settings_interface.SetBoolValue("Logging", "EnableSystemConsole", true);
	s_settings_interface.SetBoolValue("EmuCore/GS", "OsdShowFPS", false);
	s_settings_interface.SetIntValue("EmuCore/GS", "linear_present_mode", static_cast<int>(GSPostBilinearMode::Off));
	s_settings_interface.SetBoolValue("EmuCore/GS", "fxaa", false);
	s_settings_interface.SetIntValue("EmuCore/GS", "CASMode", static_cast<int>(GSCASMode::Disabled));
	s_settings_interface.SetIntValue("EmuCore/GS", "TVShader", 0);
	s_settings_interface.SetBoolValue("MemoryCards", "Slot1_Enable", true);
	s_settings_interface.SetStringValue("MemoryCards", "Slot1_Filename", "Mcd001.ps2");
	s_settings_interface.SetBoolValue("MemoryCards", "Slot2_Enable", false);
}

void Host::CommitBaseSettingChanges()
{
}

void Host::LoadSettings(SettingsInterface& si, std::unique_lock<std::mutex>& lock)
{
}

void Host::CheckForSettingsChanges(const Pcsx2Config& old_config)
{
}

bool Host::RequestResetSettings(bool folders, bool core, bool controllers, bool hotkeys, bool ui)
{
	return false;
}

void Host::SetDefaultUISettings(SettingsInterface& si)
{
}

bool Host::LocaleCircleConfirm()
{
	return false;
}

std::unique_ptr<ProgressCallback> Host::CreateHostProgressCallback()
{
	return ProgressCallback::CreateNullProgressCallback();
}

void Host::ReportInfoAsync(const std::string_view title, const std::string_view message)
{
	if (!title.empty() && !message.empty())
		INFO_LOG("ReportInfoAsync: {}: {}", title, message);
	else if (!message.empty())
		INFO_LOG("ReportInfoAsync: {}", message);
}

void Host::ReportErrorAsync(const std::string_view title, const std::string_view message)
{
	if (!title.empty() && !message.empty())
		ERROR_LOG("ReportErrorAsync: {}: {}", title, message);
	else if (!message.empty())
		ERROR_LOG("ReportErrorAsync: {}", message);
}

void Host::OpenURL(const std::string_view url)
{
}

bool Host::CopyTextToClipboard(const std::string_view text)
{
	return false;
}

std::string Host::GetTextFromClipboard()
{
	return std::string();
}

void Host::BeginTextInput()
{
}

void Host::EndTextInput()
{
}

std::optional<WindowInfo> Host::GetTopLevelWindowInfo()
{
	return GSRunner::GetPlatformWindowInfo();
}

void Host::OnInputDeviceConnected(const std::string_view identifier, const std::string_view device_name)
{
}

void Host::OnInputDeviceDisconnected(const InputBindingKey key, const std::string_view identifier)
{
}

void Host::SetMouseMode(bool relative_mode, bool hide_cursor)
{
}

void Host::SetMouseLock(bool state)
{
}

std::optional<WindowInfo> Host::AcquireRenderWindow(bool recreate_window)
{
	return GSRunner::GetPlatformWindowInfo();
}

void Host::ReleaseRenderWindow()
{
}

void Host::BeginPresentFrame()
{
}

void Host::RequestResizeHostDisplay(s32 width, s32 height)
{
}

void Host::OnVMStarting()
{
}

void Host::OnVMStarted()
{
}

void Host::OnVMDestroyed()
{
}

void Host::OnVMPaused()
{
}

void Host::OnVMResumed()
{
}

void Host::OnGameChanged(const std::string& title, const std::string& elf_override, const std::string& disc_path,
	const std::string& disc_serial, u32 disc_crc, u32 current_crc)
{
}

void Host::OnPerformanceMetricsUpdated()
{
}

void Host::OnSaveStateLoading(const std::string_view filename)
{
}

void Host::OnSaveStateLoaded(const std::string_view filename, bool was_successful)
{
}

void Host::OnSaveStateSaved(const std::string_view filename)
{
}

static std::mutex s_cpu_queue_mutex;
static std::vector<std::function<void()>> s_cpu_queue;

void Host::RunOnCPUThread(std::function<void()> function, bool block )
{
	std::unique_lock lock(s_cpu_queue_mutex);
	s_cpu_queue.push_back(std::move(function));
}

void Host::RefreshGameListAsync(bool invalidate_cache)
{
}

void Host::CancelGameListRefresh()
{
}

void Host::OnGameListFavoriteChanged(const std::string& path)
{
}

void Host::OnGameSettingsChanged(const std::string& path)
{
}

bool Host::IsFullscreen()
{
	return false;
}

void Host::SetFullscreen(bool enabled)
{
}

void Host::OnCaptureStarted(const std::string& filename)
{
}

void Host::OnCaptureStopped()
{
}

void Host::RequestExitApplication(bool allow_confirm)
{
}

void Host::RequestExitBigPicture()
{
}

void Host::RequestVMShutdown(bool allow_confirm, bool allow_save_state, bool default_save_state)
{
	VMManager::SetState(VMState::Stopping);
}

void Host::OnAchievementsLoginSuccess(const char* username, u32 points, u32 sc_points, u32 unread_messages)
{
}

void Host::OnAchievementsLoginRequested(Achievements::LoginRequestReason reason)
{
}

void Host::OnAchievementsHardcoreModeChanged(bool enabled)
{
}

void Host::OnAchievementsRefreshed()
{
}

bool Host::InBatchMode()
{
	return false;
}

bool Host::InNoGUIMode()
{
	return false;
}

bool Host::ShouldPreferHostFileSelector()
{
	return false;
}

void Host::OpenHostFileSelectorAsync(std::string_view title, bool select_directory, FileSelectorCallback callback,
	FileSelectorFilters filters, std::string_view initial_directory)
{
	callback(std::string());
}

int Host::LocaleSensitiveCompare(std::string_view lhs, std::string_view rhs)
{
	const int res = std::strncmp(lhs.data(), rhs.data(), std::min(lhs.size(), rhs.size()));
	if (res != 0)
		return res;
	return lhs.size() > rhs.size() ? 1 : (lhs.size() < rhs.size() ? -1 : 0);
}

std::optional<u32> InputManager::ConvertHostKeyboardStringToCode(const std::string_view str)
{
	return std::nullopt;
}

std::optional<std::string> InputManager::ConvertHostKeyboardCodeToString(u32 code)
{
	return std::nullopt;
}

const char* InputManager::ConvertHostKeyboardCodeToIcon(u32 code)
{
	return nullptr;
}

BEGIN_HOTKEY_LIST(g_host_hotkeys)
END_HOTKEY_LIST()
void Host::PumpMessagesOnCPUThread()
{
	std::vector<std::function<void()>> pending;
	{
		std::unique_lock lock(s_cpu_queue_mutex);
		pending.swap(s_cpu_queue);
	}
	for (auto& function : pending)
		function();
}

s32 Host::Internal::GetTranslatedStringImpl(
	const std::string_view context, const std::string_view msg, char* tbuf, size_t tbuf_space)
{
	if (msg.size() > tbuf_space)
		return -1;
	else if (msg.empty())
		return 0;

	std::memcpy(tbuf, msg.data(), msg.size());
	return static_cast<s32>(msg.size());
}

std::string Host::TranslatePluralToString(const char* context, const char* msg, const char* disambiguation, int count)
{
	TinyString count_str = TinyString::from_format("{}", count);

	std::string ret(msg);
	for (;;)
	{
		std::string::size_type pos = ret.find("%n");
		if (pos == std::string::npos)
			break;

		ret.replace(pos, pos + 2, count_str.view());
	}

	return ret;
}


static Display* s_display = nullptr;
static Window s_window = None;
static WindowInfo s_wi;
static std::atomic<bool> s_shutdown_requested{false};

bool GSRunner::CreatePlatformWindow()
{
	pxAssertRel(!s_display && s_window == None, "Tried to create window when there already was one!");

	s_display = XOpenDisplay(nullptr);
	if (!s_display)
	{
		Console.Error("Failed to open X11 display");
		return false;
	}

	int screen = DefaultScreen(s_display);
	Window root = RootWindow(s_display, screen);

	s_window = XCreateSimpleWindow(s_display, root, 0, 0, WINDOW_WIDTH, WINDOW_HEIGHT, 1,
		BlackPixel(s_display, screen), WhitePixel(s_display, screen));

	if (s_window == None)
	{
		Console.Error("Failed to create X11 window");
		XCloseDisplay(s_display);
		s_display = nullptr;
		return false;
	}

	XStoreName(s_display, s_window, "PCSX2 GS Runner");
	XSelectInput(s_display, s_window, StructureNotifyMask);

	s_wi.type = WindowInfo::Type::X11;
	s_wi.display_connection = s_display;
	s_wi.window_handle = reinterpret_cast<void*>(s_window);
	s_wi.surface_width = WINDOW_WIDTH;
	s_wi.surface_height = WINDOW_HEIGHT;
	s_wi.surface_scale = 1.0f;

	XFlush(s_display);
	PumpPlatformMessages();
	return true;
}

void GSRunner::DestroyPlatformWindow()
{
	if (s_display && s_window != None)
	{
		XDestroyWindow(s_display, s_window);
		s_window = None;
	}

	if (s_display)
	{
		XCloseDisplay(s_display);
		s_display = nullptr;
	}
}

std::optional<WindowInfo> GSRunner::GetPlatformWindowInfo()
{
	WindowInfo wi;
	if (s_display && s_window != None)
		wi = s_wi;
	else
		wi.type = WindowInfo::Type::Surfaceless;
	return wi;
}

void GSRunner::PumpPlatformMessages(bool forever)
{
	if (!s_display)
		return;

	do
	{
		while (XPending(s_display) > 0)
		{
			XEvent event;
			XNextEvent(s_display, &event);

			switch (event.type)
			{
				case ConfigureNotify:
				{
					const XConfigureEvent& configure = event.xconfigure;
					s_wi.surface_width = static_cast<u32>(configure.width);
					s_wi.surface_height = static_cast<u32>(configure.height);
					break;
				}
				case DestroyNotify:
					return;
				default:
					break;
			}
		}

		if (s_shutdown_requested.load())
			return;

		if (forever)
		{
			std::this_thread::sleep_for(std::chrono::milliseconds(1));
		}
	} while (forever && !s_shutdown_requested.load());
}

void GSRunner::StopPlatformMessagePump()
{
	s_shutdown_requested.store(true);
}
#include "pcsx2/SIO/Pad/PadDualshock2.h"
#include "pcsx2/Host/AudioStream.h"
#include "pcsx2/CDVD/ChdFileReader.h"

namespace
{
	class FrontendAudioStream;
	FrontendAudioStream* s_audio = nullptr;

	class FrontendAudioStream final : public AudioStream
	{
	public:
		FrontendAudioStream(u32 rate, const AudioStreamParameters& parameters)
			: AudioStream(rate, parameters)
		{
		}
		~FrontendAudioStream() override { s_audio = nullptr; }
		void Init() { BaseInitialize(&StereoSampleReaderImpl, false); }
		void Pull(float* out, u32 frames) { ReadFrames(out, frames); }
	};

	std::vector<s16> s_audio_out;
	double s_audio_debt = 0.0;

	std::unique_ptr<AudioStream> make_frontend_audio(u32 rate, const AudioStreamParameters& parameters)
	{
		AudioStreamParameters params = parameters;
		params.expansion_mode = AudioExpansionMode::Disabled;
		auto stream = std::make_unique<FrontendAudioStream>(rate, params);
		stream->Init();
		s_audio = stream.get();
		return stream;
	}
}

#include <sys/stat.h>

namespace
{
	constexpr u32 PLAYERS = 8;
	std::atomic<uint32_t> s_input_mask[PLAYERS]{};
	std::atomic<uint32_t> s_stick_right[PLAYERS]{};
	std::atomic<uint32_t> s_players{1};
	u32 s_applied_players = 0;

	u32 pad_of_player(u32 player, u32 players)
	{
		static constexpr u32 with_multitap[PLAYERS] = {0, 2, 3, 4, 1, 5, 6, 7};
		return players > 2 ? with_multitap[player] : player;
	}

	void write_player_settings(u32 players)
	{
		s_settings_interface.SetBoolValue("Pad", "MultitapPort1", players > 2);
		s_settings_interface.SetBoolValue("Pad", "MultitapPort2", players > 5);
		bool connected[PLAYERS] = {};
		for (u32 player = 0; player < PLAYERS; player++)
		{
			if (player == 0 || player < players)
				connected[pad_of_player(player, players)] = true;
		}
		for (u32 pad = 0; pad < PLAYERS; pad++)
		{
			const std::string section = "Pad" + std::to_string(pad + 1);
			s_settings_interface.SetStringValue(section.c_str(), "Type", connected[pad] ? "DualShock2" : "None");
		}
		s_applied_players = players;
	}
	std::vector<u8> s_save_in;
	std::vector<u8> s_save_out;
	s64 s_save_stamp = 0;
	std::string s_card_path;

	void write_card_from_save()
	{
		s_card_path = Path::Combine(Path::Combine(EmuFolders::DataRoot, "memcards"), "Mcd001.ps2");
		FileSystem::EnsureDirectoryExists(std::string(Path::GetDirectory(s_card_path)).c_str(), true, nullptr);
		if (s_save_in.empty())
			return;
		std::FILE* f = std::fopen(s_card_path.c_str(), "wb");
		if (f)
		{
			std::fwrite(s_save_in.data(), 1, s_save_in.size(), f);
			std::fclose(f);
		}
	}

	std::thread s_cpu_thread;
	std::atomic<int> s_state{0};
	std::atomic<bool> s_stop{false};
	std::vector<u32> s_frame;
	std::vector<u32> s_shown;
	u32 s_frame_width = 0;
	u32 s_frame_height = 0;
	u32 s_option_anisotropy = 1;

	void CPUThreadMain(std::string path)
	{
		if (VMManager::Internal::CPUThreadInitialize())
		{
			write_player_settings(s_players);
			VMManager::ApplySettings();
			VMBootParameters params;
			params.filename = std::move(path);
			if (VMManager::Initialize(params) == VMBootResult::StartupSuccess)
			{
				s_state = 1;
				VMManager::SetState(VMState::Running);
				while (!s_stop && VMManager::GetState() == VMState::Running)
					VMManager::Execute();
				VMManager::Shutdown(false);
			}
			else
			{
				s_state = -1;
			}
		}
		else
		{
			s_state = -1;
		}
		VMManager::Internal::CPUThreadShutdown();
	}
}

namespace {
std::unordered_map<std::string, std::string> s_shader_sources;
}

std::optional<std::string> ps2_find_shader(const char* filename)
{
	std::string_view name(filename);
	name = name.substr(name.rfind('/') == std::string_view::npos ? 0 : name.rfind('/') + 1);
	const auto it = s_shader_sources.find(std::string(name));
	if (it == s_shader_sources.end())
		return std::nullopt;
	return it->second;
}

extern const u8* g_bios_memory;
extern size_t g_bios_memory_size;

extern "C" {

void ps2_set_shader(const char* name, const char* data, size_t size)
{
	s_shader_sources[name] = std::string(data, size);
}

void ps2_set_options(uint32_t height, uint32_t anisotropy)
{
	const bool changed = s_option_height != height;
	s_option_height = height;
	s_option_anisotropy = anisotropy;
	if (changed && s_state == 1)
	{
		Host::RunOnCPUThread([height]() {
			s_settings_interface.SetFloatValue("EmuCore/GS", "upscale_multiplier", upscale_of(height));
			VMManager::ApplySettings();
		});
	}
}

bool ps2_load_path(const char* path)
{
	setenv("DISABLE_MANGOHUD", "1", 1);
	setenv("VK_LOADER_LAYERS_DISABLE", "~implicit~", 1);
	g_audio_stream_hook = &make_frontend_audio;
	if (!GSRunner::InitializeConfig())
		return false;
	if (!GSRunner::CreatePlatformWindow())
		return false;
	GSRunner::SettingsOverride();
	write_card_from_save();
	s_cpu_thread = std::thread(CPUThreadMain, std::string(path));
	for (int i = 0; i < 1200 && s_state == 0; i++)
		std::this_thread::sleep_for(std::chrono::milliseconds(100));
	return s_state == 1;
}

static std::vector<u8> s_bios_copy;

void ps2_set_bios(const uint8_t* data, size_t size)
{
	s_bios_copy.assign(data, data + size);
	g_bios_memory = s_bios_copy.data();
	g_bios_memory_size = s_bios_copy.size();
}

bool ps2_load_memory(const uint8_t* data, size_t size)
{
	g_chd_memory = data;
	g_chd_memory_size = size;
	return ps2_load_path(kMemoryChdName);
}

void ps2_set_save(const uint8_t* data, size_t size)
{
	s_save_in.assign(data, data + size);
}

const uint8_t* ps2_get_save(size_t* size, bool* changed)
{
	*size = 0;
	*changed = false;
	struct stat st;
	if (s_card_path.empty() || ::stat(s_card_path.c_str(), &st) != 0)
		return nullptr;
	const s64 stamp = static_cast<s64>(st.st_mtim.tv_sec) * 1000000000 + st.st_mtim.tv_nsec;
	if (stamp != s_save_stamp || s_save_out.empty())
	{
		auto data = FileSystem::ReadBinaryFile(s_card_path.c_str());
		if (!data)
			return nullptr;
		*changed = !s_save_out.empty() && *data != s_save_out;
		s_save_out = std::move(*data);
		s_save_stamp = stamp;
	}
	*size = s_save_out.size();
	return s_save_out.data();
}

void ps2_set_input(uint32_t port, uint32_t mask)
{
	if (port < PLAYERS)
		s_input_mask[port] = mask;
}

void ps2_set_stick_right(uint32_t port, uint32_t stick)
{
	if (port < PLAYERS)
		s_stick_right[port] = stick;
}

void ps2_set_players(uint32_t count)
{
	s_players = std::clamp<u32>(count, 1, PLAYERS);
}

static void apply_pad_on_cpu_thread(u32 pad, uint32_t mask, uint32_t stick)
{
	using P = PadDualshock2;
	static constexpr u32 table[16] = {
		P::PAD_CIRCLE, P::PAD_CROSS, P::PAD_SELECT, P::PAD_START, P::PAD_RIGHT, P::PAD_LEFT, P::PAD_UP, P::PAD_DOWN,
		P::PAD_R1, P::PAD_L1, P::PAD_TRIANGLE, P::PAD_SQUARE, P::PAD_L2, P::PAD_R2, P::PAD_L3, P::PAD_R3};
	for (u32 i = 0; i < 16; i++)
		Pad::SetControllerState(pad, table[i], ((mask >> i) & 1) ? 1.0f : 0.0f);
	const float x = static_cast<s8>((mask >> 16) & 0xFF) / 127.0f;
	const float y = static_cast<s8>((mask >> 24) & 0xFF) / 127.0f;
	Pad::SetControllerState(pad, P::PAD_L_RIGHT, x > 0 ? x : 0.0f);
	Pad::SetControllerState(pad, P::PAD_L_LEFT, x < 0 ? -x : 0.0f);
	Pad::SetControllerState(pad, P::PAD_L_UP, y > 0 ? y : 0.0f);
	Pad::SetControllerState(pad, P::PAD_L_DOWN, y < 0 ? -y : 0.0f);
	const float right_x = static_cast<s8>(stick & 0xFF) / 127.0f;
	const float right_y = static_cast<s8>((stick >> 8) & 0xFF) / 127.0f;
	Pad::SetControllerState(pad, P::PAD_R_RIGHT, right_x > 0 ? right_x : 0.0f);
	Pad::SetControllerState(pad, P::PAD_R_LEFT, right_x < 0 ? -right_x : 0.0f);
	Pad::SetControllerState(pad, P::PAD_R_UP, right_y > 0 ? right_y : 0.0f);
	Pad::SetControllerState(pad, P::PAD_R_DOWN, right_y < 0 ? -right_y : 0.0f);
}

static void apply_input_on_cpu_thread()
{
	const u32 players = s_players;
	if (players != s_applied_players)
	{
		write_player_settings(players);
		VMManager::ApplySettings();
	}
	for (u32 player = 0; player < players; player++)
		apply_pad_on_cpu_thread(pad_of_player(player, players), s_input_mask[player], s_stick_right[player]);
}

namespace
{
	std::atomic<bool> s_snapshot_pending{false};
	std::atomic<bool> s_snapshot_ready{false};
	std::mutex s_snapshot_mutex;
	std::vector<u32> s_snapshot_frame;
	u32 s_snapshot_width = 0;
	u32 s_snapshot_height = 0;
}

bool ps2_run_frame()
{
	if (s_state != 1)
		return false;
	GSRunner::PumpPlatformMessages();

	bool fresh = false;
	if (s_snapshot_ready.exchange(false))
	{
		std::lock_guard lock(s_snapshot_mutex);
		s_shown.swap(s_snapshot_frame);
		s_frame_width = s_snapshot_width;
		s_frame_height = s_snapshot_height;
		fresh = true;
	}

	if (!s_snapshot_pending.exchange(true))
	{
		Host::RunOnCPUThread([]() {
			apply_input_on_cpu_thread();
			u32 width = 0;
			u32 height = 0;
			std::vector<u32> frame;
			if (MTGS::SaveMemorySnapshot(0, 0, true, true, &width, &height, &frame) && !frame.empty())
			{
				for (u32& p : frame)
					p = (p & 0xFF00FF00u) | ((p & 0xFFu) << 16) | ((p >> 16) & 0xFFu);
				{
					std::lock_guard lock(s_snapshot_mutex);
					s_snapshot_frame.swap(frame);
					s_snapshot_width = width;
					s_snapshot_height = height;
				}
				s_snapshot_ready = true;
			}
			s_snapshot_pending = false;
		});
	}
	return fresh;
}

const int16_t* ps2_get_audio(uint32_t* frames)
{
	*frames = 0;
	if (!s_audio)
		return nullptr;
	s_audio_debt += 48000.0 / 60.0;
	const u32 want = static_cast<u32>(s_audio_debt);
	s_audio_debt -= want;
	std::vector<float> tmp(want * 2);
	s_audio->Pull(tmp.data(), want);
	s_audio_out.resize(want * 2);
	for (u32 i = 0; i < want * 2; i++)
	{
		const float v = std::clamp(tmp[i], -1.0f, 1.0f);
		s_audio_out[i] = static_cast<s16>(v * 32767.0f);
	}
	*frames = want;
	return s_audio_out.data();
}

const uint32_t* ps2_get_pixels(uint32_t* width, uint32_t* height)
{
	*width = s_frame_width;
	*height = s_frame_height;
	return s_shown.empty() ? nullptr : s_shown.data();
}

namespace
{
	std::vector<u8> s_state_blob;

	std::string state_path()
	{
		return Path::Combine(EmuFolders::DataRoot, "autosave.tmp");
	}

	// The machine is only touched on its own thread, between two frames of the game.
	bool run_between_frames(std::function<bool()> function)
	{
		auto done = std::make_shared<std::promise<bool>>();
		std::future<bool> result = done->get_future();
		Host::RunOnCPUThread([done, function = std::move(function)]() { done->set_value(function()); });
		for (int step = 0; step < 30000; step++)
		{
			if (result.wait_for(std::chrono::milliseconds(1)) == std::future_status::ready)
				return result.get();
			GSRunner::PumpPlatformMessages();
		}
		return false;
	}
}

const uint8_t* ps2_get_state(size_t* size)
{
	*size = 0;
	if (s_state != 1)
		return nullptr;
	const std::string path = state_path();
	const bool saved = run_between_frames([path]() {
		Error error;
		std::unique_ptr<ArchiveEntryList> entries = SaveState_DownloadState(&error);
		if (!entries || !SaveState_ZipToDisk(std::move(entries), nullptr, path.c_str(), &error))
		{
			Console.Error("save state: %s", error.GetDescription().c_str());
			return false;
		}
		return true;
	});
	if (!saved)
		return nullptr;
	std::optional<std::vector<u8>> data = FileSystem::ReadBinaryFile(path.c_str());
	FileSystem::DeleteFilePath(path.c_str());
	if (!data.has_value())
		return nullptr;
	s_state_blob = std::move(data.value());
	*size = s_state_blob.size();
	return s_state_blob.data();
}

bool ps2_set_state(const uint8_t* data, size_t size)
{
	if (s_state != 1)
		return false;
	const std::string path = state_path();
	if (!FileSystem::WriteBinaryFile(path.c_str(), data, size))
		return false;
	const bool loaded = run_between_frames([path]() {
		Error error;
		if (!VMManager::LoadState(path.c_str(), &error))
		{
			Console.Error("save state: %s", error.GetDescription().c_str());
			return false;
		}
		return true;
	});
	FileSystem::DeleteFilePath(path.c_str());
	return loaded;
}

void ps2_unload()
{
	s_stop = true;
	Host::RunOnCPUThread([]() { VMManager::SetState(VMState::Stopping); });
	if (s_cpu_thread.joinable())
		s_cpu_thread.join();
	GSRunner::DestroyPlatformWindow();
	s_state = 0;
}
}
