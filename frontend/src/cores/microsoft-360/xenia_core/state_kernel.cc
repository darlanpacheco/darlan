// The save state of the Xbox 360 core: the kernel objects, the guest threads and, around them, the guest memory.
//
// Guest memory already holds most of an object (dispatch headers, KTHREAD, mutant lists), so what goes in the file is
// what only the host knows. A thread is saved only while it waits in a kernel call: it is rebuilt by making that call
// again on a new host stack. The host side of the objects the new process made on its own boot is kept where the file
// has the same object, and everything else it made is dropped without being destroyed, as destructors free guest memory
// that no longer is theirs.
#include <map>
#include <string>
#include <vector>

#include "xenia/base/logging.h"
#include "xenia/base/threading.h"
#include "xenia/cpu/backend/backend.h"
#include "xenia/cpu/processor.h"
#include "xenia/cpu/thread_state.h"
#include "xenia/emulator.h"
#include "xenia/kernel/guest_scheduler.h"
#include "xenia/kernel/kernel_state.h"
#include "xenia/kernel/util/object_table.h"
#include "xenia/kernel/xevent.h"
#include "xenia/kernel/xfile.h"
#include "xenia/kernel/xmodule.h"
#include "xenia/kernel/xmutant.h"
#include "xenia/kernel/xnotifylistener.h"
#include "xenia/kernel/xsemaphore.h"
#include "xenia/kernel/xsession.h"
#include "xenia/kernel/xthread.h"
#include "xenia/memory.h"
#include "xenia/vfs/virtual_file_system.h"
#include "xenia_core/state.h"

namespace xe {
namespace kernel {
extern uint32_t next_xthread_id_;
}  // namespace kernel
using namespace xe::kernel;

namespace {

void WriteString(StateWriter& state, const std::string& text) {
  state.Value(static_cast<uint32_t>(text.size()));
  state.Bytes(text.data(), text.size());
}

std::string ReadString(StateReader& state) {
  const auto size = state.Value<uint32_t>();
  std::string text(state.ok() && size < 65536 ? size : 0, '\0');
  state.Bytes(text.data(), text.size());
  return text;
}

struct Registers {
  uint64_t r[32];
  uint64_t ctr;
  uint64_t lr;
  uint64_t msr;
  double f[32];
  vec128_t v[128];
  uint32_t cr[8];
  uint32_t fpscr;
  uint8_t xer_ca, xer_ov, xer_so, vscr_sat;
};

struct ThreadRecord {
  XThread::CreationParams params{};
  uint32_t id, tls_static, tls_dynamic, tls_size, pcr, stack_alloc_base, stack_alloc_size, stack_base, stack_limit;
  int32_t priority, base_priority, boost;
  uint8_t guest, main, running, cpu;
  // 0 finished, 1 never ran and is queued, 2 never ran and is suspended, 3 waiting in a kernel call
  uint8_t mode;
  uint32_t thunk;
};

struct Record {
  uint32_t type, handle, guest_object, pointer_refs;
  int32_t handle_refs;
  uint8_t allocated, host_object;
  std::string name;
  std::string key;  // what finds the same object in another process: a module's path, a host thread's name
  ThreadRecord thread{};
  Registers registers{};
  std::string path;
  uint32_t access = 0;
  uint64_t position = 0;
  uint64_t find_index = 0;
  uint8_t synchronous = 0, alertable = 0, buffered = 0;
  uint64_t mask = 0;
  uint32_t is_system = 0, max_version = 0;
  std::vector<uint32_t> notifications;  // key, id, data
};

// "XAM Task Worker 0 (0100002C)" without the handle.
std::string HostName(const std::string& name) { return name.substr(0, name.rfind(" (")); }

}  // namespace

class StateKernel {
 public:
  static bool Save(Emulator* emulator, StateWriter& state);
  static bool Load(Emulator* emulator, StateReader& state);

 private:
  static void Detach(util::ObjectTable* table, XObject* object);
  static void Attach(util::ObjectTable* table, XObject* object, uint32_t handle, int32_t refs);
  static std::string Key(XObject* object);
  static void WriteRecord(StateWriter& state, const Record& record);
  static bool ReadRecord(StateReader& state, Record& record);
  static XObject* Create(KernelState* kernel_state, const Record& record);
  static void ApplyThread(KernelState* kernel_state, XThread* thread, const Record& record);
};

std::string StateKernel::Key(XObject* object) {
  if (object->type() == XObject::Type::Module) {
    return static_cast<XModule*>(object)->path();
  }
  if (object->type() == XObject::Type::Thread && !static_cast<XThread*>(object)->is_guest_thread()) {
    return HostName(static_cast<XThread*>(object)->thread_name());
  }
  return {};
}

void StateKernel::WriteRecord(StateWriter& state, const Record& record) {
  state.Value(record.type);
  state.Value(record.handle);
  state.Value(record.guest_object);
  state.Value(record.pointer_refs);
  state.Value(record.handle_refs);
  state.Value(record.allocated);
  state.Value(record.host_object);
  WriteString(state, record.name);
  WriteString(state, record.key);
  switch (static_cast<XObject::Type>(record.type)) {
    case XObject::Type::Thread:
      state.Value(record.thread);
      state.Value(record.registers);
      break;
    case XObject::Type::File:
      WriteString(state, record.path);
      state.Value(record.access);
      state.Value(record.position);
      state.Value(record.find_index);
      state.Value(record.synchronous);
      state.Value(record.alertable);
      state.Value(record.buffered);
      break;
    case XObject::Type::NotifyListener:
      state.Value(record.mask);
      state.Value(record.is_system);
      state.Value(record.max_version);
      state.Value(static_cast<uint32_t>(record.notifications.size()));
      state.Bytes(record.notifications.data(), record.notifications.size() * 4);
      break;
    default:
      break;
  }
}

bool StateKernel::ReadRecord(StateReader& state, Record& record) {
  record.type = state.Value<uint32_t>();
  record.handle = state.Value<uint32_t>();
  record.guest_object = state.Value<uint32_t>();
  record.pointer_refs = state.Value<uint32_t>();
  record.handle_refs = state.Value<int32_t>();
  record.allocated = state.Value<uint8_t>();
  record.host_object = state.Value<uint8_t>();
  record.name = ReadString(state);
  record.key = ReadString(state);
  switch (static_cast<XObject::Type>(record.type)) {
    case XObject::Type::Thread:
      state.Bytes(&record.thread, sizeof(record.thread));
      state.Bytes(&record.registers, sizeof(record.registers));
      break;
    case XObject::Type::File:
      record.path = ReadString(state);
      record.access = state.Value<uint32_t>();
      record.position = state.Value<uint64_t>();
      record.find_index = state.Value<uint64_t>();
      record.synchronous = state.Value<uint8_t>();
      record.alertable = state.Value<uint8_t>();
      record.buffered = state.Value<uint8_t>();
      break;
    case XObject::Type::NotifyListener: {
      record.mask = state.Value<uint64_t>();
      record.is_system = state.Value<uint32_t>();
      record.max_version = state.Value<uint32_t>();
      const auto count = state.Value<uint32_t>();
      record.notifications.resize(state.ok() && count < 65536 ? count : 0);
      state.Bytes(record.notifications.data(), record.notifications.size() * 4);
      break;
    }
    default:
      break;
  }
  return state.ok();
}

bool StateKernel::Save(Emulator* emulator, StateWriter& state) {
  auto* kernel_state = emulator->kernel_state();
  auto* table = kernel_state->object_table();
  std::vector<Record> records;
  for (const auto& object : table->GetAllObjects()) {
    if (object->handles().empty()) {
      continue;
    }
    Record record;
    record.type = static_cast<uint32_t>(object->type());
    record.handle = object->handles()[0];
    record.guest_object = object->guest_object_ptr_;
    record.pointer_refs = object->pointer_ref_count_.load() - 1;  // the list's own reference
    record.handle_refs = table->LookupTable(record.handle)->handle_ref_count;
    record.allocated = object->allocated_guest_object_;
    record.host_object = object->host_object_;
    record.name = object->name_;
    record.key = Key(object.get());
    if (object->type() == XObject::Type::Thread) {
      auto* thread = static_cast<XThread*>(object.get());
      auto& t = record.thread;
      const auto& links = thread->scheduler_links_;
      t.params = thread->creation_params_;
      t.id = thread->thread_id_;
      t.tls_static = thread->tls_static_address_;
      t.tls_dynamic = thread->tls_dynamic_address_;
      t.tls_size = thread->tls_total_size_;
      t.pcr = thread->pcr_address_;
      t.stack_alloc_base = thread->stack_alloc_base_;
      t.stack_alloc_size = thread->stack_alloc_size_;
      t.stack_base = thread->stack_base_;
      t.stack_limit = thread->stack_limit_;
      t.priority = thread->priority_;
      t.base_priority = thread->base_priority_;
      t.boost = thread->boost_amount_;
      t.guest = thread->guest_thread_;
      t.main = thread->main_thread_;
      t.running = thread->running_;
      t.cpu = static_cast<uint8_t>(links.cpu < 0 ? 0 : links.cpu);
      auto* context = thread->thread_state_ ? thread->thread_state_->context() : nullptr;
      if (t.guest && thread->fiber_ && context) {
        if (!links.has_run) {
          t.mode = links.queued ? 1 : 2;
        } else if (links.blocked && context->extern_pc && context->host_depth == 1) {
          t.mode = 3;
          t.thunk = context->extern_pc;
        } else if (thread->running_) {
          XELOGE("State save: thread {:X} is not waiting (queued={} suspended={} blocked={} thunk={:08X} depth={})",
                 t.id, links.queued, links.suspended, links.blocked, context->extern_pc, context->host_depth);
          return false;
        }
        auto& g = record.registers;
        std::memcpy(g.r, context->r, sizeof(g.r));
        std::memcpy(g.f, context->f, sizeof(g.f));
        std::memcpy(g.v, context->v, sizeof(g.v));
        g.ctr = context->ctr;
        g.lr = context->lr;
        g.msr = context->msr;
        const uint32_t cr[8] = {context->cr0.value, context->cr1.value, context->cr2.value, context->cr3.value,
                                context->cr4.value, context->cr5.value, context->cr6.value, context->cr7.value};
        std::memcpy(g.cr, cr, sizeof(cr));
        g.fpscr = context->fpscr.value;
        g.xer_ca = context->xer_ca;
        g.xer_ov = context->xer_ov;
        g.xer_so = context->xer_so;
        g.vscr_sat = context->vscr_sat;
      }
    } else if (object->type() == XObject::Type::File) {
      auto* file = static_cast<XFile*>(object.get());
      record.path = file->file_->entry()->absolute_path();
      record.access = file->file_->file_access();
      record.position = file->position_.load();
      record.find_index = file->find_index_;
      record.synchronous = file->is_synchronous_;
      record.alertable = file->is_alertable_;
      record.buffered = file->is_buffered_;
    } else if (object->type() == XObject::Type::NotifyListener) {
      auto* listener = static_cast<XNotifyListener*>(object.get());
      record.mask = listener->mask_;
      record.is_system = listener->is_system_;
      record.max_version = listener->max_version_;
      for (const auto& [key, value] : listener->notifications_) {
        record.notifications.push_back(key);
        record.notifications.push_back(static_cast<uint32_t>(value.first));
        record.notifications.push_back(value.second);
      }
    }
    records.push_back(std::move(record));
  }

  state.Value(static_cast<uint32_t>(records.size()));
  for (const auto& record : records) {
    WriteRecord(state, record);
  }
  state.Value(static_cast<uint32_t>(table->name_table_.size()));
  for (const auto& [name, handle] : table->name_table_) {
    WriteString(state, std::string(name.view()));
    state.Value(handle);
  }
  state.Value(next_xthread_id_);
  state.Value(kernel_state->notification_position_);
  state.Value(kernel_state->has_notified_startup_);
  state.Value(kernel_state->has_notified_live_startup_);
  state.Value(kernel_state->has_notified_xmp_startup_);
  emulator->memory()->SaveState(state);
  return true;
}

void StateKernel::Detach(util::ObjectTable* table, XObject* object) {
  for (const auto handle : object->handles_) {
    if (auto* entry = table->LookupTable(handle); entry && entry->object == object) {
      entry->object = nullptr;
      entry->handle_ref_count = 0;
    }
  }
  object->handles_.clear();
  if (auto it = table->allocated_bodies_.find(object->guest_object_ptr_);
      it != table->allocated_bodies_.end() && it->second == object) {
    table->allocated_bodies_.erase(it);
  }
}

void StateKernel::Attach(util::ObjectTable* table, XObject* object, uint32_t handle, int32_t refs) {
  const bool host = (handle & XObject::kHandleHostBase) == XObject::kHandleHostBase;
  const uint32_t plain =
      object->type() == XObject::Type::Socket && !host ? handle + XObject::kHandleBase : handle;
  const uint32_t slot = util::ObjectTable::GetHandleSlot(plain, host);
  uint32_t capacity = host ? table->host_table_capacity_ : table->table_capacity_;
  while (slot >= capacity) {
    capacity = std::max(16 * 1024u, capacity * 2);
    table->Resize(capacity, host);
  }
  auto& entry = host ? table->host_table_[slot] : table->table_[slot];
  entry.object = object;
  entry.handle_ref_count = refs;
  object->handles_.push_back(handle);
  object->Retain();
}

// A bare object of the record's type, out of the table and with no guest memory of its own yet.
XObject* StateKernel::Create(KernelState* kernel_state, const Record& record) {
  const bool host = record.host_object;
  XObject* object = nullptr;
  switch (static_cast<XObject::Type>(record.type)) {
    case XObject::Type::Event:
      object = new XEvent(kernel_state, host);
      break;
    case XObject::Type::Semaphore:
      object = new XSemaphore(kernel_state, host);
      break;
    case XObject::Type::Mutant:
      object = new XMutant(kernel_state, host);
      break;
    case XObject::Type::Thread: {
      const auto& t = record.thread;
      if (!t.guest) {
        return nullptr;
      }
      object = new XThread(kernel_state, t.params.stack_size, t.params.xapi_thread_startup, t.params.start_address,
                           t.params.start_context, t.params.creation_flags, true, t.main, t.params.guest_process);
      break;
    }
    case XObject::Type::File: {
      vfs::File* file = nullptr;
      vfs::FileAction action;
      const auto status = kernel_state->file_system()->OpenFile(
          nullptr, record.path, vfs::FileDisposition::kOpen, record.access, false, false, &file, &action);
      if (XFAILED(status)) {
        XELOGE("State load: {} did not open ({:08X})", record.path, status);
        return nullptr;
      }
      auto* x = new XFile(kernel_state, file, record.synchronous, record.alertable, record.buffered);
      x->position_ = record.position;
      x->find_index_ = record.find_index;
      object = x;
      break;
    }
    case XObject::Type::NotifyListener: {
      auto* listener = new XNotifyListener(kernel_state);
      listener->wait_handle_ = xe::threading::Event::CreateAutoResetEvent(!record.notifications.empty());
      listener->mask_ = record.mask;
      listener->is_system_ = record.is_system;
      listener->max_version_ = record.max_version;
      for (size_t i = 0; i + 2 < record.notifications.size(); i += 3) {
        listener->notifications_[record.notifications[i]] = {
            static_cast<XNotificationID>(record.notifications[i + 1]), record.notifications[i + 2]};
      }
      object = listener;
      break;
    }
    case XObject::Type::Session:
      object = new XSession(kernel_state);
      break;
    default:
      return nullptr;
  }
  Detach(kernel_state->object_table(), object);
  return object;
}

void StateKernel::ApplyThread(KernelState* kernel_state, XThread* thread, const Record& record) {
  const auto& t = record.thread;
  kernel_state->UnregisterThread(thread);
  thread->thread_id_ = t.id;
  kernel_state->RegisterThread(thread);
  thread->tls_static_address_ = t.tls_static;
  thread->tls_dynamic_address_ = t.tls_dynamic;
  thread->tls_total_size_ = t.tls_size;
  thread->pcr_address_ = t.pcr;
  thread->stack_alloc_base_ = t.stack_alloc_base;
  thread->stack_alloc_size_ = t.stack_alloc_size;
  thread->stack_base_ = t.stack_base;
  thread->stack_limit_ = t.stack_limit;
  thread->priority_ = t.priority;
  thread->base_priority_ = t.base_priority;
  thread->boost_amount_ = t.boost;
  thread->running_ = t.running;
  if (!t.guest) {
    // The thread itself goes on with what it was doing: only the guest addresses change.
    if (thread->thread_state_) {
      auto* context = thread->thread_state_->context();
      if (context->r[13] != t.pcr) {
        context->r[1] = t.stack_base;
        context->r[13] = t.pcr;
      }
      kernel_state->memory()->TranslateVirtual<X_KPCR*>(t.pcr)->host_stash = reinterpret_cast<uint64_t>(context);
    }
    return;
  }

  thread->thread_state_ = new cpu::ThreadState(kernel_state->processor(), t.id, t.stack_base, t.pcr);
  auto* context = thread->thread_state_->context();
  context->kernel_state = kernel_state;
  const auto& g = record.registers;
  std::memcpy(context->r, g.r, sizeof(g.r));
  std::memcpy(context->f, g.f, sizeof(g.f));
  std::memcpy(context->v, g.v, sizeof(g.v));
  context->ctr = g.ctr;
  context->lr = g.lr;
  context->msr = g.msr;
  context->cr0.value = g.cr[0];
  context->cr1.value = g.cr[1];
  context->cr2.value = g.cr[2];
  context->cr3.value = g.cr[3];
  context->cr4.value = g.cr[4];
  context->cr5.value = g.cr[5];
  context->cr6.value = g.cr[6];
  context->cr7.value = g.cr[7];
  context->fpscr.value = g.fpscr;
  context->xer_ca = g.xer_ca;
  context->xer_ov = g.xer_ov;
  context->xer_so = g.xer_so;
  context->vscr_sat = g.vscr_sat;
  kernel_state->memory()->TranslateVirtual<X_KPCR*>(t.pcr)->host_stash = reinterpret_cast<uint64_t>(context);
  thread->fiber_exit_event_ = xe::threading::Event::CreateManualResetEvent(t.mode == 0);
  thread->thread_name_ = fmt::format("XThread{:04X} ({:08X})", t.id, record.handle);
  if (t.mode == 0) {
    return;
  }

  xe::threading::Fiber::CreationParameters fiber_params;
  fiber_params.stack_size = 16 * 1024 * 1024;
  const uint32_t thunk = t.thunk;
  thread->fiber_ = xe::threading::Fiber::Create(fiber_params, [thread, kernel_state, thunk]() {
    kernel_state->guest_scheduler()->ExitIfTerminated();
    thread->running_ = true;
    if (!thunk) {
      thread->Execute();
      return;
    }
    kernel_state->processor()->backend()->PrepareForReentry(thread->thread_state_->context());
    kernel_state->processor()->ExecuteRaw(thread->thread_state_, thunk);
    thread->Exit(0);
  });
  // Where the guest block says it ran, so the scheduler puts it back there.
  thread->SetActiveCpu(t.cpu);
  if (t.mode != 2) {
    kernel_state->guest_scheduler()->MarkReady(thread);
  }
}

bool StateKernel::Load(Emulator* emulator, StateReader& state) {
  auto* kernel_state = emulator->kernel_state();
  auto* table = kernel_state->object_table();
  auto* scheduler = kernel_state->guest_scheduler();

  const auto count = state.Value<uint32_t>();
  if (!state.ok() || count > 1000000) {
    return false;
  }
  std::vector<Record> records(count);
  for (auto& record : records) {
    if (!ReadRecord(state, record)) {
      return false;
    }
  }
  std::vector<std::pair<std::string, uint32_t>> names(state.Value<uint32_t>() & 0xFFFF);
  for (auto& [name, handle] : names) {
    name = ReadString(state);
    handle = state.Value<uint32_t>();
  }
  const auto next_thread_id = state.Value<uint32_t>();
  const auto notification_position = state.Value<uint32_t>();
  const auto notified = state.Value<bool>();
  const auto notified_live = state.Value<bool>();
  const auto notified_xmp = state.Value<bool>();
  if (!state.ok()) {
    return false;
  }

  // What this process has: kept where the file has the same object, dropped otherwise.
  std::vector<XObject*> present;
  std::multimap<std::pair<uint32_t, std::string>, XObject*> by_key;
  std::map<uint32_t, XObject*> by_handle;
  for (const auto& object : table->GetAllObjects()) {
    if (object->handles().empty()) {
      continue;
    }
    // Held for good: a dropped object must never reach its destructor.
    object->Retain();
    present.push_back(object.get());
    const auto key = Key(object.get());
    if (!key.empty()) {
      by_key.emplace(std::make_pair(static_cast<uint32_t>(object->type()), key), object.get());
    }
    by_handle[object->handles()[0]] = object.get();
  }
  std::vector<XObject*> kept(records.size(), nullptr);
  for (size_t i = 0; i < records.size(); ++i) {
    const auto& record = records[i];
    if (!record.key.empty()) {
      auto it = by_key.find({record.type, record.key});
      if (it != by_key.end()) {
        kept[i] = it->second;
        by_key.erase(it);
      }
      continue;
    }
    if (static_cast<XObject::Type>(record.type) == XObject::Type::Thread) {
      continue;
    }
    auto it = by_handle.find(record.handle);
    if (it != by_handle.end() && static_cast<uint32_t>(it->second->type()) == record.type &&
        it->second->guest_object_ptr_ == record.guest_object &&
        static_cast<XObject::Type>(record.type) != XObject::Type::File) {
      kept[i] = it->second;
    }
  }
  for (auto* object : present) {
    if (object->type() == XObject::Type::Thread && static_cast<XThread*>(object)->is_guest_thread()) {
      auto* thread = static_cast<XThread*>(object);
      XObject::AbandonCooperativeWait(thread);
      scheduler->ForgetThread(thread);
      kernel_state->UnregisterThread(thread);
    }
    Detach(table, object);
  }
  kernel_state->notify_listeners_.clear();
  table->name_table_.clear();

  if (!emulator->memory()->LoadState(state)) {
    return false;
  }

  std::vector<XObject*> objects(records.size(), nullptr);
  uint32_t reused = 0;
  uint32_t created = 0;
  uint32_t missing = 0;
  for (size_t i = 0; i < records.size(); ++i) {
    const auto& record = records[i];
    XObject* object = kept[i];
    if (object) {
      reused++;
    } else {
      object = Create(kernel_state, record);
      if (!object) {
        missing++;
        XELOGE("State load: no object for handle {:08X} type {} {}", record.handle, record.type, record.key);
        continue;
      }
      created++;
      object->pointer_ref_count_ = record.pointer_refs > 1 ? record.pointer_refs - 1 : 0;  // Attach adds one
    }
    object->guest_object_ptr_ = record.guest_object;
    object->allocated_guest_object_ = record.allocated;
    object->name_ = record.name;
    Attach(table, object, record.handle, record.handle_refs);
    if (record.allocated) {
      table->AddAllocatedBody(record.guest_object, object);
    }
    objects[i] = object;
  }
  for (const auto& [name, handle] : names) {
    table->name_table_.emplace(string_key_case::create(name), handle);
  }
  for (size_t i = 0; i < records.size(); ++i) {
    if (objects[i] && objects[i]->type() == XObject::Type::Thread) {
      ApplyThread(kernel_state, static_cast<XThread*>(objects[i]), records[i]);
    }
    if (objects[i] && objects[i]->type() == XObject::Type::NotifyListener) {
      kernel_state->notify_listeners_.push_back(retain_object(static_cast<XNotifyListener*>(objects[i])));
    }
  }
  next_xthread_id_ = next_thread_id;
  kernel_state->notification_position_ = notification_position;
  kernel_state->has_notified_startup_ = notified;
  kernel_state->has_notified_live_startup_ = notified_live;
  kernel_state->has_notified_xmp_startup_ = notified_xmp;

  // The host primitives, now that every owner thread is in the table.
  for (size_t i = 0; i < records.size(); ++i) {
    if (!objects[i]) {
      continue;
    }
    if (!kept[i]) {
      switch (objects[i]->type()) {
        case XObject::Type::Event: {
          auto* event = static_cast<XEvent*>(objects[i]);
          auto* header = emulator->memory()->TranslateVirtual<X_DISPATCH_HEADER*>(records[i].guest_object);
          event->manual_reset_ = header->type == X_OBJECT_TYPES::EventNotificationObject;
          event->event_ = event->manual_reset_ ? xe::threading::Event::CreateManualResetEvent(false)
                                               : xe::threading::Event::CreateAutoResetEvent(false);
          break;
        }
        case XObject::Type::Semaphore: {
          auto* semaphore = static_cast<XSemaphore*>(objects[i]);
          auto* guest = emulator->memory()->TranslateVirtual<X_KSEMAPHORE*>(records[i].guest_object);
          semaphore->maximum_count_ = guest->limit;
          semaphore->host_count_ = 0;
          semaphore->semaphore_ = xe::threading::Semaphore::Create(0, guest->limit);
          break;
        }
        case XObject::Type::Mutant:
          static_cast<XMutant*>(objects[i])->free_signal_ = xe::threading::Semaphore::Create(0, 1);
          break;
        default:
          break;
      }
    }
    objects[i]->RebuildFromGuest();
  }
  XELOGE("State load: {} objects kept, {} made, {} missing", reused, created, missing);
  return true;
}

bool SaveKernelState(Emulator* emulator, StateWriter& state) { return StateKernel::Save(emulator, state); }
bool LoadKernelState(Emulator* emulator, StateReader& state) { return StateKernel::Load(emulator, state); }

}  // namespace xe
