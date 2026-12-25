
#pragma once

#include <atomic>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>
#include <robin-map_include_tsl/robin_map.h>
#include "common/io_file.h"
#include "common/logging/formatter.h"
#include "core/file_sys_devices/base_device.h"
#include "core/file_sys_directories/base_directory.h"
#include "core/file_sys/ifile.h"

namespace Core::FileSys {

[[nodiscard]] std::filesystem::path OverlayPath(const std::filesystem::path& base,
                                                std::string_view suffix);

[[nodiscard]] std::optional<std::filesystem::path> BaseGameFromOverlay(
    const std::filesystem::path& path);

[[nodiscard]] std::optional<std::filesystem::path> ResolveGameRoot(
    const std::filesystem::path& root);

#ifdef _WIN64
inline constexpr bool NeedsCaseInsensitiveSearch = false;
#else
inline constexpr bool NeedsCaseInsensitiveSearch = true;
#endif

class MntPoints {
public:
    static bool ignore_game_patches;
    struct MntPair {
        std::filesystem::path host_path;
        std::string mount;
        bool read_only;
        std::vector<std::shared_ptr<IBackend>> backends;
    };

    enum class HostPathType {
        Default,
        Base,
        Patch,
        Mod
    };

    explicit MntPoints() = default;
    ~MntPoints() = default;

    std::shared_ptr<IBackend> CreateBackend(const std::filesystem::path& host_path, bool read_only);

    void Mount(const std::filesystem::path& host_folder, const std::string& guest_folder,
               bool read_only = false);
    void Unmount(const std::string& guest_folder);
    void UnmountAll();

    std::filesystem::path GetHostPath(std::string_view guest_directory,
                                      bool* is_read_only = nullptr,
                                      HostPathType host_path = HostPathType::Default);
    using IterateDirectoryCallback =
        std::function<void(const std::filesystem::path& host_path, bool is_file)>;
    void IterateDirectory(std::string_view guest_directory,
                          const IterateDirectoryCallback& callback);

    bool Exists(std::string_view guest_path);

    bool IsDirectory(std::string_view guest_path);
    bool Stat(std::string_view guest_path, FileStat& out);

    std::unique_ptr<IFile> Open(std::string_view guest_path, bool writable = false);
    std::unique_ptr<IFile> Open(std::string_view guest_path, Common::FS::FileAccessMode mode);

    std::unique_ptr<IDirectory> OpenDir(std::string_view guest_path);

    std::optional<std::vector<u8>> ReadFile(std::string_view guest_path);

    static std::optional<std::string> SanitizeGuestPath(std::string_view path);

    void InvalidateCache(std::string_view guest_path = "");
    const MntPair* GetMountFromHostPath(const std::string& host_path) {
        const auto host_norm = std::filesystem::path(host_path).generic_string();
        std::scoped_lock lock{m_mutex};
        const auto it = std::ranges::find_if(m_mnt_pairs, [&](const MntPair& mount) {
            const auto mnt_host = mount.host_path.generic_string();
            return host_norm == mnt_host || host_norm.starts_with(mnt_host + "/");
        });
        return it == m_mnt_pairs.end() ? nullptr : &*it;
    }

    const MntPair* GetMount(std::string_view guest_path) {
        std::string normalized;
        if (guest_path.find("..") != std::string_view::npos ||
            guest_path.find("//") != std::string_view::npos) {
            normalized = std::filesystem::path(guest_path).lexically_normal().generic_string();
            guest_path = normalized;
        }
        std::scoped_lock lock{m_mutex};
        const auto it = std::ranges::find_if(m_mnt_pairs, [&](const auto& mount) {
            return guest_path == mount.mount || guest_path.starts_with(mount.mount + "/");
        });
        return it == m_mnt_pairs.end() ? nullptr : &*it;
    }

private:
    std::vector<std::string> CollectChildMountSegments(std::string_view dir);
    std::vector<MntPair> m_mnt_pairs;
    std::vector<std::filesystem::path> path_parts;
    tsl::robin_map<std::filesystem::path, std::filesystem::path> path_cache;
    std::mutex m_mutex;
};

enum class FileType {
    Regular,
    Directory,
    Device,
    Socket,
    Equeue,
    Blockpool,
};

struct File {
    std::atomic_bool is_opened{};
    std::atomic<FileType> type{FileType::Regular};
    std::atomic<u32> ref_count{1};
    std::atomic<s32> m_flags{0};
    std::filesystem::path m_host_name;
    std::string m_guest_name;
    std::unique_ptr<IFile> handle;
    std::mutex m_mutex;
    std::shared_ptr<Directories::BaseDirectory> directory;
    std::shared_ptr<Devices::BaseDevice> device;

    bool IsBackendOpen() const {
        return handle && handle->IsOpen();
    }

    s64 Read(void* dst, u64 size) {
        return handle ? handle->Read(dst, size) : -1;
    }

    s64 Write(const void* src, u64 size) {
        return handle ? handle->Write(src, size) : -1;
    }

    bool Seek(s64 offset, Common::FS::SeekOrigin origin = Common::FS::SeekOrigin::SetOrigin) {
        return handle ? handle->Seek(offset, origin) : false;
    }

    s64 Tell() const {
        return handle ? static_cast<s64>(handle->Tell()) : -1;
    }

    u64 GetSize() const {
        return handle ? handle->Size() : 0;
    }

    bool Flush() {
        return handle ? handle->Flush() : false;
    }

    bool IsReadOnly() const {
        return handle ? handle->IsReadOnly() : false;
    }

    bool IsWriteOnly() const {
        return handle ? handle->IsWriteOnly() : false;
    }

    Common::FS::IOFile* GetHostFile() const {
        return handle ? handle->GetHostFile() : nullptr;
    }
};

class HandleTable {
public:
    HandleTable() = default;
    virtual ~HandleTable() = default;

    int CreateHandle();
    void DeleteHandle(int d);
    File* UnrefHandle(int d);
    int DuplicateHandleFrom(int old_fd, int min_fd = 0, bool cloexec = false);
    int DuplicateHandleTo(int old_fd, int target_fd, bool cloexec = false);
    s32 GetFdFlags(int d);
    void SetFdFlags(int d, s32 flags);
    File* GetFile(int d);
    File* GetSocket(int d);
    std::vector<int> GetSocketHandles();
    File* GetFile(const std::filesystem::path& host_name);
    int GetFileDescriptor(File* file);

    void CreateStdHandles();
    void FlushAll();

private:
    std::vector<File*> m_files;
    std::vector<s32> m_fd_flags;
    std::mutex m_mutex;
};

}
