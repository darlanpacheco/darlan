// The save state of the Xbox 360 core: the machine written part by part, and read back in the same order.
#ifndef XENIA_CORE_STATE_H_
#define XENIA_CORE_STATE_H_

#include <cstdint>
#include <cstring>
#include <type_traits>
#include <vector>

class StateWriter {
 public:
  void Bytes(const void* data, size_t size) {
    const auto* bytes = static_cast<const uint8_t*>(data);
    out_.insert(out_.end(), bytes, bytes + size);
  }
  template <typename T>
  void Value(const T& value) {
    static_assert(std::is_trivially_copyable_v<T> && !std::is_pointer_v<T>);
    Bytes(&value, sizeof(T));
  }
  const std::vector<uint8_t>& data() const { return out_; }
  void clear() { out_.clear(); }

 private:
  std::vector<uint8_t> out_;
};

// Reading past the end fails for good and gives zeros, so a part checks ok() once, at its end.
class StateReader {
 public:
  StateReader(const uint8_t* data, size_t size) : data_(data), size_(size) {}
  void Bytes(void* target, size_t size) {
    if (!ok_ || size > size_ - at_) {
      ok_ = false;
      std::memset(target, 0, size);
      return;
    }
    std::memcpy(target, data_ + at_, size);
    at_ += size;
  }
  template <typename T>
  T Value() {
    static_assert(std::is_trivially_copyable_v<T> && !std::is_pointer_v<T>);
    T value;
    Bytes(&value, sizeof(T));
    return value;
  }
  bool ok() const { return ok_; }

 private:
  const uint8_t* data_;
  size_t size_;
  size_t at_ = 0;
  bool ok_ = true;
};

#endif
