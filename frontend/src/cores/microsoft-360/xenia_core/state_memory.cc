// The guest memory in the save state: every heap's page table, and the pages of the heaps that own them.
// The physical aliases (A, C and E) are views of the physical heap, so only their tables are written.
#include <algorithm>

#include "xenia/base/memory.h"
#include "xenia/memory.h"
#include "xenia_core/state.h"

namespace xe {

void BaseHeap::SaveState(StateWriter& state, bool contents) {
  state.Value(uint32_t(page_table_.size()));
  for (size_t i = 0; i < page_table_.size(); i++) {
    PageEntry page = page_table_[i];
    state.Value(page.qword);
    if (!contents || !(page.state & kMemoryAllocationCommit)) {
      continue;
    }
    uint8_t* address = TranslateRelative(i * page_size_);
    const bool hidden = !(page.current_protect & kMemoryProtectRead);
    memory::PageAccess old_access = memory::PageAccess::kNoAccess;
    if (hidden) {
      memory::Protect(address, page_size_, memory::PageAccess::kReadOnly, &old_access);
    }
    // Most committed pages were never written; a zero page is one byte in the file.
    const bool zero = address[0] == 0 && std::memcmp(address, address + 1, page_size_ - 1) == 0;
    state.Value(zero);
    if (!zero) {
      state.Bytes(address, page_size_);
    }
    if (hidden) {
      memory::Protect(address, page_size_, old_access, nullptr);
    }
  }
}

bool BaseHeap::LoadState(StateReader& state, bool contents) {
  if (state.Value<uint32_t>() != page_table_.size()) {
    return false;
  }
  unreserved_page_count_ = 0;
  for (size_t i = 0; i < page_table_.size() && state.ok(); i++) {
    PageEntry page;
    page.qword = state.Value<uint64_t>();
    page_table_[i] = page;
    if (!page.state) {
      unreserved_page_count_++;
      continue;
    }
    if (!(page.state & kMemoryAllocationCommit)) {
      continue;
    }
    uint8_t* address = TranslateRelative(i * page_size_);
    if (contents) {
      memory::AllocFixed(address, page_size_, memory::AllocationType::kCommit, memory::PageAccess::kReadWrite);
      memory::Protect(address, page_size_, memory::PageAccess::kReadWrite, nullptr);
      if (state.Value<bool>()) {
        std::memset(address, 0, page_size_);
      } else {
        state.Bytes(address, page_size_);
      }
    }
    memory::PageAccess access = memory::PageAccess::kNoAccess;
    if (page.current_protect & kMemoryProtectWrite) {
      access = memory::PageAccess::kReadWrite;
    } else if (page.current_protect & kMemoryProtectRead) {
      access = memory::PageAccess::kReadOnly;
    }
    memory::Protect(address, page_size_, access, nullptr);
  }
  RebuildFreeBlocks();
  return state.ok();
}

void Memory::SaveState(StateWriter& state) {
  auto global_lock = global_critical_region_.Acquire();
  heaps_.v00000000.SaveState(state, true);
  heaps_.v40000000.SaveState(state, true);
  heaps_.v80000000.SaveState(state, true);
  heaps_.v90000000.SaveState(state, true);
  heaps_.physical.SaveState(state, true);
  heaps_.vA0000000.SaveState(state, false);
  heaps_.vC0000000.SaveState(state, false);
  heaps_.vE0000000.SaveState(state, false);
}

bool Memory::LoadState(StateReader& state) {
  auto global_lock = global_critical_region_.Acquire();
  // The aliases go last: their protection is the one the guest sees through them.
  const bool loaded =
      heaps_.v00000000.LoadState(state, true) && heaps_.v40000000.LoadState(state, true) &&
      heaps_.v80000000.LoadState(state, true) && heaps_.v90000000.LoadState(state, true) &&
      heaps_.physical.LoadState(state, true) && heaps_.vA0000000.LoadState(state, false) &&
      heaps_.vC0000000.LoadState(state, false) && heaps_.vE0000000.LoadState(state, false);
  // The GPU keeps copies of physical memory and only learns of writes it watches for, so it is told that all of it
  // changed. The A alias covers the whole of it.
  heaps_.vA0000000.TriggerCallbacks(global_critical_region_.Acquire(), 0xA0000000, 0x20000000, true, false, true, true,
                                    false);
  return loaded;
}

}  // namespace xe
