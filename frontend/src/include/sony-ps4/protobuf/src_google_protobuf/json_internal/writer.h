
#ifndef GOOGLE_PROTOBUF_JSON_INTERNAL_WRITER_H__
#define GOOGLE_PROTOBUF_JSON_INTERNAL_WRITER_H__

#include <cstddef>
#include <cstdint>
#include <string>
#include <tuple>
#include <type_traits>
#include <utility>

#include "abseil-cpp_absl/strings/numbers.h"
#include "abseil-cpp_absl/strings/str_format.h"
#include "abseil-cpp_absl/strings/string_view.h"
#include "protobuf/src_google_protobuf/io/strtod.h"
#include "protobuf/src_google_protobuf/io/zero_copy_sink.h"
#include "protobuf/src_google_protobuf/io/zero_copy_stream.h"
#include "protobuf/src_google_protobuf/stubs/status_macros.h"

#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {
namespace json_internal {
struct WriterOptions {
  bool add_whitespace = false;
  bool always_print_fields_with_no_presence = false;
  bool always_print_enums_as_ints = false;
  bool preserve_proto_field_names = false;
  bool unquote_int64_if_possible = false;
  bool allow_legacy_nonconformant_behavior = false;
};

template <typename Tuple, typename F, size_t... i>
void EachInner(const Tuple& value, F f, std::index_sequence<i...>) {
  int ignored[] = {
      (f(std::get<i>(value)), 0)...};
  (void)ignored;
}

template <typename Tuple, typename F>
void Each(const Tuple& value, F f) {
  EachInner(value, f, std::make_index_sequence<std::tuple_size_v<Tuple>>());
}

template <typename... T>
struct Quoted {
  std::tuple<T...> value;
};

template <typename... T>
static Quoted<T...> MakeQuoted(T... t) {
  return Quoted<T...>{std::make_tuple(t...)};
}

class JsonWriter {
 public:
  JsonWriter(io::ZeroCopyOutputStream* out, WriterOptions options)
      : sink_(out), options_(options) {}

  const WriterOptions& options() const { return options_; }

  void Push() { ++indent_; }
  void Pop() { --indent_; }


  void Write(absl::string_view str) { sink_.Append(str.data(), str.size()); }

  void Write(char c) { sink_.Append(&c, 1); }

  void Write(double val) {
    if (!MaybeWriteSpecialFp(val)) {
      Write(io::SimpleDtoa(val));
    }
  }

  void Write(float val) {
    if (!MaybeWriteSpecialFp(val)) {
      Write(io::SimpleFtoa(val));
    }
  }

  void Write(int32_t val) {
    char buf[absl::numbers_internal::kFastToBufferSize];
    char* end = absl::numbers_internal::FastIntToBuffer(val, buf);
    Write(absl::string_view(buf, static_cast<size_t>(end - buf)));
  }

  void Write(uint32_t val) {
    char buf[absl::numbers_internal::kFastToBufferSize];
    char* end = absl::numbers_internal::FastIntToBuffer(val, buf);
    Write(absl::string_view(buf, static_cast<size_t>(end - buf)));
  }

  void Write(int64_t val) {
    char buf[absl::numbers_internal::kFastToBufferSize];
    char* end = absl::numbers_internal::FastIntToBuffer(val, buf);
    Write(absl::string_view(buf, static_cast<size_t>(end - buf)));
  }

  void Write(uint64_t val) {
    char buf[absl::numbers_internal::kFastToBufferSize];
    char* end = absl::numbers_internal::FastIntToBuffer(val, buf);
    Write(absl::string_view(buf, static_cast<size_t>(end - buf)));
  }

  template <typename... Ts>
  void Write(Quoted<Ts...> val) {
    Write('"');
    Each(val.value, [this](auto x) { this->WriteQuoted(x); });
    Write('"');
  }

  template <typename... Ts>
  auto Write(Ts... args) ->
      std::enable_if_t<sizeof...(Ts) != 1, void> {
    Each(std::make_tuple(args...), [this](auto x) { this->Write(x); });
  }

  void Whitespace(absl::string_view ws) {
    if (options_.add_whitespace) {
      Write(ws);
    }
  }

  void NewLine() {
    Whitespace("\n");
    for (int i = 0; i < indent_; ++i) {
      Whitespace(" ");
    }
  }

  void WriteComma(bool& is_first) {
    if (is_first) {
      is_first = false;
      return;
    }
    Write(",");
  }

  void WriteBase64(absl::string_view str);

  std::string& ScratchBuf() { return scratch_buf_; }

 private:
  template <typename T>
  void WriteQuoted(T val) {
    Write(val);
  }

  void WriteQuoted(absl::string_view val) { WriteEscapedUtf8(val); }
  void WriteQuoted(const std::string& val) { WriteEscapedUtf8(val); }

  bool MaybeWriteSpecialFp(double val);

  void WriteEscapedUtf8(absl::string_view str);
  void WriteUEscape(uint16_t val);

  io::zc_sink_internal::ZeroCopyStreamByteSink sink_;
  WriterOptions options_;
  int indent_ = 0;

  std::string scratch_buf_;
};
}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"
#endif
