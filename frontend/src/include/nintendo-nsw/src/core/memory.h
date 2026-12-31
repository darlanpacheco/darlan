

#pragma once

#include <cstddef>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <vector>

#include "common/guest_memory_access.h"
#include "common/scratch_buffer.h"
#include "common/typed_address.h"
#include "common/guest_memory.h"
#include "common/result.h"

namespace Common {
enum class MemoryPermission : u32;
struct PageTable;
}

namespace Core {
class System;
class GPUDirtyMemoryManager;
}

namespace Kernel {
class KProcess;
}

namespace Tegra {
class MemoryManager;
}

namespace Core::Memory {

enum class NCEAccessFaultAction {
    Unmapped,
    Retry,
    Instruction,
};

enum : u64 {
    TLS_ENTRY_SIZE = 0x200,

    DEFAULT_STACK_SIZE = 0x100000,
};

class Memory final : public GuestMemoryAccess {
public:
    explicit Memory(Core::System& system);
    ~Memory();

    Memory(const Memory&) = delete;
    Memory& operator=(const Memory&) = delete;

    Memory(Memory&&) = default;
    Memory& operator=(Memory&&) = delete;

    static constexpr bool HAS_FLUSH_INVALIDATION = false;

    void Reset();

    void SetCurrentPageTable(Kernel::KProcess& process);

    void MapMemoryRegion(Common::PageTable& page_table, Common::ProcessAddress base, u64 size,
                         Common::PhysicalAddress target, Common::MemoryPermission perms,
                         bool separate_heap);

    void UnmapRegion(Common::PageTable& page_table, Common::ProcessAddress base, u64 size,
                     bool separate_heap);

    void ProtectRegion(Common::PageTable& page_table, Common::ProcessAddress base, u64 size,
                       Common::MemoryPermission perms);

    [[nodiscard]] bool IsValidVirtualAddress(Common::ProcessAddress vaddr) const;

    [[nodiscard]] bool IsValidVirtualAddressRange(Common::ProcessAddress base, u64 size) const;

    u8* GetPointer(Common::ProcessAddress vaddr);
    u8* GetPointerSilent(Common::ProcessAddress vaddr) override;

    template <typename T>
    T* GetPointer(Common::ProcessAddress vaddr) {
        return reinterpret_cast<T*>(GetPointer(vaddr));
    }

    [[nodiscard]] const u8* GetPointer(Common::ProcessAddress vaddr) const;

    template <typename T>
    const T* GetPointer(Common::ProcessAddress vaddr) const {
        return reinterpret_cast<T*>(GetPointer(vaddr));
    }

    u8 Read8(Common::ProcessAddress addr);

    u16 Read16(Common::ProcessAddress addr);

    u32 Read32(Common::ProcessAddress addr);

    u64 Read64(Common::ProcessAddress addr);

    void Write8(Common::ProcessAddress addr, u8 data);

    void Write16(Common::ProcessAddress addr, u16 data);

    void Write32(Common::ProcessAddress addr, u32 data) override;

    void Write64(Common::ProcessAddress addr, u64 data);

    bool WriteExclusive8(Common::ProcessAddress addr, u8 data, u8 expected);

    bool WriteExclusive16(Common::ProcessAddress addr, u16 data, u16 expected);

    bool WriteExclusive32(Common::ProcessAddress addr, u32 data, u32 expected);

    bool WriteExclusive64(Common::ProcessAddress addr, u64 data, u64 expected);

    bool WriteExclusive128(Common::ProcessAddress addr, u128 data, u128 expected);

    std::string ReadCString(Common::ProcessAddress vaddr, std::size_t max_length);

    bool ReadBlock(Common::ProcessAddress src_addr, void* dest_buffer, std::size_t size) override;

    bool ReadBlockUnsafe(Common::ProcessAddress src_addr, void* dest_buffer, std::size_t size) override;

    const u8* GetSpan(const VAddr src_addr, const std::size_t size) const;
    u8* GetSpan(const VAddr src_addr, const std::size_t size) override;

    bool WriteBlock(Common::ProcessAddress dest_addr, const void* src_buffer, std::size_t size) override;

    bool WriteBlockUnsafe(Common::ProcessAddress dest_addr, const void* src_buffer,
                          std::size_t size) override;

    bool CopyBlock(Common::ProcessAddress dest_addr, Common::ProcessAddress src_addr,
                   std::size_t size);

    bool ZeroBlock(Common::ProcessAddress dest_addr, std::size_t size) override;

    Result InvalidateDataCache(Common::ProcessAddress dest_addr, std::size_t size);

    Result StoreDataCache(Common::ProcessAddress dest_addr, std::size_t size);

    Result FlushDataCache(Common::ProcessAddress dest_addr, std::size_t size);

    void RasterizerMarkRegionCached(Common::ProcessAddress vaddr, u64 size, bool cached) override;

    void MarkRegionDebug(Common::ProcessAddress vaddr, u64 size, bool debug);

    void SetGPUDirtyManagers(std::span<Core::GPUDirtyMemoryManager> managers);

    NCEAccessFaultAction InvalidateNCE(Common::ProcessAddress vaddr, size_t size);

    bool InvalidateSeparateHeap(void* fault_address);

private:
    Core::System& system;

    struct Impl;
    std::unique_ptr<Impl> impl;
};

template <typename T, GuestMemoryFlags FLAGS>
using CpuGuestMemory = GuestMemory<Core::Memory::Memory, T, FLAGS>;
template <typename T, GuestMemoryFlags FLAGS>
using CpuGuestMemoryScoped = GuestMemoryScoped<Core::Memory::Memory, T, FLAGS>;

}
