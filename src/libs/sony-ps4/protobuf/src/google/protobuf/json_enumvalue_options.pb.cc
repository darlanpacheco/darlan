
#include "protobuf/src_google_protobuf/json_enumvalue_options.pb.h"

#include <algorithm>
#include <type_traits>
#include "protobuf/src_google_protobuf/io/coded_stream.h"
#include "protobuf/src_google_protobuf/generated_message_tctable_impl.h"
#include "protobuf/src_google_protobuf/internal_visibility.h"
#include "protobuf/src_google_protobuf/extension_set.h"
#include "protobuf/src_google_protobuf/generated_message_util.h"
#include "protobuf/src_google_protobuf/wire_format_lite.h"
#include "protobuf/src_google_protobuf/descriptor.h"
#include "protobuf/src_google_protobuf/generated_message_reflection.h"
#include "protobuf/src_google_protobuf/reflection_ops.h"
#include "protobuf/src_google_protobuf/wire_format.h"

#include "protobuf/src_google_protobuf/port_def.inc"
PROTOBUF_PRAGMA_INIT_SEG
namespace _pb = ::google::protobuf;
namespace _pbi = ::google::protobuf::internal;
namespace _fl = ::google::protobuf::internal::field_layout;
#ifdef PROTOBUF_MESSAGE_GLOBALS
namespace {
PROTOBUF_CONSTINIT ::google::protobuf::internal::ReflectionData
    file_reflection_data[] = {
        {&::_pbi::kDescriptorMethods, &::descriptor_table_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto, nullptr,},
};
}
#endif
namespace pb {
namespace enumvalue {
class JsonEnumValueOptions::_Internal {
 public:
  using HasBits = decltype(::std::declval<JsonEnumValueOptions>()._impl_._has_bits_);
  static constexpr ::int32_t kHasBitsOffset =
      8 * PROTOBUF_FIELD_OFFSET(JsonEnumValueOptions, _impl_._has_bits_);
};

constexpr JsonEnumValueOptions::ParseTableT_ JsonEnumValueOptions::InternalGenerateParseTable_(const ::_pbi::ClassData* class_data) {
  return ParseTableT_{
    {
      PROTOBUF_FIELD_OFFSET(JsonEnumValueOptions, _impl_._has_bits_),
      0,
      1, 0,
      offsetof(ParseTableT_, field_lookup_table),
      4294967294,
      offsetof(ParseTableT_, field_entries),
      1,
      0,
      offsetof(ParseTableT_, field_names),
      class_data,
      nullptr,
      ::_pbi::TcParser::GenericFallback,
      #ifdef PROTOBUF_PREFETCH_PARSE_TABLE
      ::_pbi::TcParser::GetTable<::pb::enumvalue::JsonEnumValueOptions>(),
      #endif
    }, {{
      {::_pbi::TcParser::FastUS1,
       {10, 0, 0,
        PROTOBUF_FIELD_OFFSET(JsonEnumValueOptions, _impl_.string_)}},
    }}, {{
      65535, 65535
    }}, {{
      {PROTOBUF_FIELD_OFFSET(JsonEnumValueOptions, _impl_.string_), _Internal::kHasBitsOffset + 0, 0, (0 | ::_fl::kFcOptional | ::_fl::kUtf8String | ::_fl::kRepAString)},
    }},
    {{
      "\41\6\0\0\0\0\0\0"
      "pb.enumvalue.JsonEnumValueOptions"
      "string"
    }},
  };
}


inline constexpr JsonEnumValueOptions::Impl_::Impl_(
    [[maybe_unused]] ::google::protobuf::internal::InternalVisibility visibility,
    ::_pbi::ConstantInitialized) noexcept
      : string_(
            &::google::protobuf::internal::fixed_address_empty_string,
            ::_pbi::ConstantInitialized()) {}

template <typename>
constexpr JsonEnumValueOptions::JsonEnumValueOptions(::_pbi::ConstantInitialized,
                       const ::_pbi::ClassData* PROTOBUF_NONNULL class_data)
    : Super_(
#if defined(PROTOBUF_CUSTOM_VTABLE)
          class_data
#endif
          ),
      _impl_(internal_visibility(), ::_pbi::ConstantInitialized()) {
}
inline void* PROTOBUF_NONNULL JsonEnumValueOptions::PlacementNew_(
    const void* PROTOBUF_NONNULL, void* PROTOBUF_NONNULL mem,
    ::google::protobuf::Arena* PROTOBUF_NULLABLE arena) {
  return ::new (mem) JsonEnumValueOptions(arena);
}
constexpr auto JsonEnumValueOptions::InternalNewImpl_() {
  return ::google::protobuf::internal::MessageCreator::CopyInit(sizeof(JsonEnumValueOptions), alignof(JsonEnumValueOptions));
}
constexpr auto JsonEnumValueOptions::InternalGenerateClassData_(
    const MessageLite& prototype,
    const ::google::protobuf::internal::TcParseTableBase* tc_table) {
  return ::google::protobuf::internal::ClassDataFull{
      ::google::protobuf::internal::ClassData{
          &prototype,
#ifndef PROTOBUF_MESSAGE_GLOBALS
          &_table_.header,
#else
          tc_table,
#endif
          nullptr,
          &JsonEnumValueOptions::MergeImpl,
          Super_::GetNewImpl<JsonEnumValueOptions>(),
#if defined(PROTOBUF_CUSTOM_VTABLE)
          &JsonEnumValueOptions::SharedDtor,
          Super_::GetClearImpl<JsonEnumValueOptions>(), &JsonEnumValueOptions::ByteSizeLong,
              &JsonEnumValueOptions::_InternalSerialize,
#endif
          PROTOBUF_FIELD_OFFSET(JsonEnumValueOptions, _impl_._cached_size_),
          false,
      },
#ifdef PROTOBUF_MESSAGE_GLOBALS
      &file_reflection_data[0],
#else
      &::_pbi::kDescriptorMethods,
      &descriptor_table_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto,
      nullptr,
#endif
  };
}
struct JsonEnumValueOptionsGlobalsTypeInternal : ::_pbi::MessageGlobalsBase {
  constexpr JsonEnumValueOptionsGlobalsTypeInternal()
      :
#ifndef PROTOBUF_MESSAGE_GLOBALS
        _default(::_pbi::ConstantInitialized{},
                 JsonEnumValueOptions_class_data_.base())
#else
        MessageGlobalsBase(JsonEnumValueOptions::InternalGenerateClassData_(
            _default, &JsonEnumValueOptions_globals_._table.header)),
        _default(::_pbi::ConstantInitialized{}, GetClassData()),
        _table(::_pbi::PrivateAccess::GenerateParseTable<JsonEnumValueOptions>(
            GetClassData()))
#endif
  {
  }
  ~JsonEnumValueOptionsGlobalsTypeInternal() {}
  union {
    alignas(::_pbi::kMaxMessageAlignment) JsonEnumValueOptions _default;
  };
#ifdef PROTOBUF_MESSAGE_GLOBALS
  decltype(::_pbi::PrivateAccess::GenerateParseTable<JsonEnumValueOptions>(
      ::std::declval<const ::_pbi::ClassData*>())) _table;
#endif
};
#ifdef PROTOBUF_MESSAGE_GLOBALS
static_assert(PROTOBUF_FIELD_OFFSET(JsonEnumValueOptionsGlobalsTypeInternal, _default) ==
              ::_pbi::MessageGlobalsBase::OffsetToDefault());
#endif

PROTOBUF_ATTRIBUTE_NO_DESTROY PROTOBUF_CONSTINIT PROTOBUF_EXPORT
    PROTOBUF_ATTRIBUTE_INIT_PRIORITY1 PROTOBUF_MESSAGE_GLOBALS_CONST JsonEnumValueOptionsGlobalsTypeInternal JsonEnumValueOptions_globals_
        PROTOBUF_MESSAGE_GLOBALS_SECTION(.data.rel.ro);
#if defined(PROTOBUF_CUSTOM_VTABLE)
namespace {
const ::_pbi::ClassData* JsonEnumValueOptions_get_class_data() {
#ifdef PROTOBUF_MESSAGE_GLOBALS
  return JsonEnumValueOptions_globals_.GetClassData();
#else
  return JsonEnumValueOptions_class_data_.base();
#endif
}
}
#endif
}
}
static constexpr const ::_pb::EnumDescriptor* PROTOBUF_NONNULL* PROTOBUF_NULLABLE
    file_level_enum_descriptors_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto = nullptr;
static constexpr const ::_pb::ServiceDescriptor* PROTOBUF_NONNULL* PROTOBUF_NULLABLE
    file_level_service_descriptors_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto = nullptr;
const ::uint32_t
    TableStruct_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto::offsets[] ABSL_ATTRIBUTE_SECTION_VARIABLE(
        protodesc_cold) = {
        0x081,
        PROTOBUF_FIELD_OFFSET(::pb::enumvalue::JsonEnumValueOptions, _impl_._has_bits_),
        4,
        PROTOBUF_FIELD_OFFSET(::pb::enumvalue::JsonEnumValueOptions, _impl_.string_),
        0,
};

static const ::_pbi::MigrationSchema
    schemas[] ABSL_ATTRIBUTE_SECTION_VARIABLE(protodesc_cold) = {
        {0, sizeof(::pb::enumvalue::JsonEnumValueOptions)},
};
static const ::_pbi::MessageGlobalsBase* PROTOBUF_NONNULL const
    file_message_globals[] = {
        &::pb::enumvalue::JsonEnumValueOptions_globals_,
};
const char descriptor_table_protodef_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto[] ABSL_ATTRIBUTE_SECTION_VARIABLE(
    protodesc_cold) = {
    "\n,google/protobuf/json_enumvalue_options"
    ".proto\022\014pb.enumvalue\032 google/protobuf/de"
    "scriptor.proto\"(\n\024JsonEnumValueOptions\022\016"
    "\n\006string\030\001 \001(\tX\001:\\\n\004json\022!.google.protob"
    "uf.EnumValueOptions\030\346\007 \001(\0132\".pb.enumvalu"
    "e.JsonEnumValueOptionsB\006\262\001\003\010\217Nb\010editions"
    "p\351\007"
};
static const ::_pbi::DescriptorTable* PROTOBUF_NONNULL const
    descriptor_table_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto_deps[1] = {
        &::descriptor_table_google_2fprotobuf_2fdescriptor_2eproto,
};
static ::absl::once_flag descriptor_table_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto_once;
PROTOBUF_CONSTINIT const ::_pbi::DescriptorTable descriptor_table_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto = {
    false,
    false,
    243,
    descriptor_table_protodef_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto,
    "google/protobuf/json_enumvalue_options.proto",
    &descriptor_table_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto_once,
    descriptor_table_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto_deps,
    1,
    1,
    schemas,
    file_message_globals,
    TableStruct_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto::offsets,
    file_level_enum_descriptors_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto,
    file_level_service_descriptors_google_2fprotobuf_2fjson_5fenumvalue_5foptions_2eproto,
};
namespace pb {
namespace enumvalue {

JsonEnumValueOptions::JsonEnumValueOptions(::google::protobuf::Arena* PROTOBUF_NULLABLE arena)
#if defined(PROTOBUF_CUSTOM_VTABLE)
    : Super_(arena, JsonEnumValueOptions_get_class_data()) {
#else
    : Super_(arena) {
#endif
  SharedCtor(arena);
}
PROTOBUF_NDEBUG_INLINE JsonEnumValueOptions::Impl_::Impl_(
    [[maybe_unused]] ::google::protobuf::internal::InternalVisibility visibility,
    [[maybe_unused]] ::google::protobuf::Arena* PROTOBUF_NULLABLE arena, const Impl_& from,
    [[maybe_unused]] const ::pb::enumvalue::JsonEnumValueOptions& from_msg)
      : _has_bits_{from._has_bits_},
        string_(arena, from.string_) {}

JsonEnumValueOptions::JsonEnumValueOptions(
    ::google::protobuf::Arena* PROTOBUF_NULLABLE arena,
    const JsonEnumValueOptions& from)
#if defined(PROTOBUF_CUSTOM_VTABLE)
    : Super_(arena, JsonEnumValueOptions_get_class_data()) {

#else
    : Super_(arena) {
#endif
  JsonEnumValueOptions* const _this = this;
  (void)_this;
  _internal_metadata_.MergeFrom<::google::protobuf::UnknownFieldSet>(
      from._internal_metadata_);
  new (&_impl_) Impl_(internal_visibility(), arena, from._impl_, from);

}
PROTOBUF_NDEBUG_INLINE JsonEnumValueOptions::Impl_::Impl_(
    [[maybe_unused]] ::google::protobuf::internal::InternalVisibility visibility,
    [[maybe_unused]] ::google::protobuf::Arena* PROTOBUF_NULLABLE arena)
      : string_(arena) {}

inline void JsonEnumValueOptions::SharedCtor(::_pb::Arena* PROTOBUF_NULLABLE arena) {
  new (&_impl_) Impl_(internal_visibility(), arena);
}
JsonEnumValueOptions::~JsonEnumValueOptions() {
  SharedDtor(*this);
}
inline void JsonEnumValueOptions::SharedDtor(MessageLite& self) {
  JsonEnumValueOptions& this_ = static_cast<JsonEnumValueOptions&>(self);
  if constexpr (::_pbi::DebugHardenCheckHasBitConsistency()) {
    this_.CheckHasBitConsistency();
  }
  this_._internal_metadata_.Delete<::google::protobuf::UnknownFieldSet>();
  ABSL_DCHECK(this_.GetArena() == nullptr);
  this_._impl_.string_.Destroy();
  this_._impl_.~Impl_();
}

#ifndef PROTOBUF_MESSAGE_GLOBALS
PROTOBUF_CONSTINIT PROTOBUF_ATTRIBUTE_INIT_PRIORITY1 const
    ::google::protobuf::internal::ClassDataFull JsonEnumValueOptions_class_data_ =
        JsonEnumValueOptions::InternalGenerateClassData_(JsonEnumValueOptions_globals_._default);

PROTOBUF_ATTRIBUTE_WEAK const ::google::protobuf::internal::ClassData* PROTOBUF_NONNULL
JsonEnumValueOptions::GetClassData() const {
  ::google::protobuf::internal::PrefetchToLocalCache(&JsonEnumValueOptions_class_data_);
  ::google::protobuf::internal::PrefetchToLocalCache(JsonEnumValueOptions_class_data_.tc_table);
  return JsonEnumValueOptions_class_data_.base();
}
#else
PROTOBUF_ATTRIBUTE_WEAK const ::google::protobuf::internal::ClassData* PROTOBUF_NONNULL
JsonEnumValueOptions::GetClassData() const {
  ::google::protobuf::internal::PrefetchToLocalCache(&JsonEnumValueOptions_globals_);
  ::google::protobuf::internal::PrefetchToLocalCache(
      ::google::protobuf::internal::MessageGlobalsBase::ToParseTableBase(&JsonEnumValueOptions_globals_));
  return JsonEnumValueOptions_globals_.GetClassData();
}
#endif
#ifndef PROTOBUF_MESSAGE_GLOBALS
PROTOBUF_CONSTINIT
PROTOBUF_ATTRIBUTE_INIT_PRIORITY1 const JsonEnumValueOptions::ParseTableT_
    JsonEnumValueOptions::_table_ =
        JsonEnumValueOptions::InternalGenerateParseTable_(JsonEnumValueOptions_class_data_.base());
#endif
PROTOBUF_NOINLINE void JsonEnumValueOptions::Clear() {
  auto& this_ [[maybe_unused]] = *this;
  ::google::protobuf::internal::TSanWrite(&_impl_);
  ::uint32_t cached_has_bits [[maybe_unused]] = 0;

  cached_has_bits = this_._impl_._has_bits_[0];
  if (CheckHasBit(cached_has_bits, 0x00000001U)) {
    this_._impl_.string_.ClearNonDefaultToEmpty();
  }
  _impl_._has_bits_.Clear();
  _internal_metadata_.Clear<::google::protobuf::UnknownFieldSet>();
}

#if defined(PROTOBUF_CUSTOM_VTABLE)
::uint8_t* PROTOBUF_NONNULL JsonEnumValueOptions::_InternalSerialize(
    const ::google::protobuf::MessageLite& base, ::uint8_t* PROTOBUF_NONNULL target,
    ::google::protobuf::io::EpsCopyOutputStream* PROTOBUF_NONNULL stream) {
  const JsonEnumValueOptions& this_ = static_cast<const JsonEnumValueOptions&>(base);
#else
::uint8_t* PROTOBUF_NONNULL JsonEnumValueOptions::_InternalSerialize(
    ::uint8_t* PROTOBUF_NONNULL target,
    ::google::protobuf::io::EpsCopyOutputStream* PROTOBUF_NONNULL stream) const {
  const JsonEnumValueOptions& this_ = *this;
#endif
  if constexpr (::_pbi::DebugHardenCheckHasBitConsistency()) {
    this_.CheckHasBitConsistency();
  }
  ::uint32_t cached_has_bits = 0;
  (void)cached_has_bits;

  cached_has_bits = this_._impl_._has_bits_[0];
  if (CheckHasBit(cached_has_bits, 0x00000001U)) {
    const ::absl::string_view _s = this_._internal_string();
    ::google::protobuf::internal::WireFormatLite::VerifyUtf8String(
        _s.data(), static_cast<int>(_s.length()), ::google::protobuf::internal::WireFormatLite::SERIALIZE, "pb.enumvalue.JsonEnumValueOptions.string");
    target = stream->WriteStringMaybeAliased(1, _s, target);
  }

  if (ABSL_PREDICT_FALSE(this_._internal_metadata_.have_unknown_fields())) {
    target =
        ::_pbi::WireFormat::InternalSerializeUnknownFieldsToArray(
            this_._internal_metadata_.unknown_fields<::google::protobuf::UnknownFieldSet>(::google::protobuf::UnknownFieldSet::default_instance), target, stream);
  }
  return target;
}

#if defined(PROTOBUF_CUSTOM_VTABLE)
::size_t JsonEnumValueOptions::ByteSizeLong(const MessageLite& base) {
  const JsonEnumValueOptions& this_ = static_cast<const JsonEnumValueOptions&>(base);
#else
::size_t JsonEnumValueOptions::ByteSizeLong() const {
  const JsonEnumValueOptions& this_ = *this;
#endif
  ::size_t total_size = 0;

  ::uint32_t cached_has_bits [[maybe_unused]] = 0;

   {
    cached_has_bits = this_._impl_._has_bits_[0];
    if (CheckHasBit(cached_has_bits, 0x00000001U)) {
      total_size += 1 + ::google::protobuf::internal::WireFormatLite::StringSize(
                                      this_._internal_string());
    }
  }
  return this_.MaybeComputeUnknownFieldsSize(total_size,
                                             &this_._impl_._cached_size_);
}

void JsonEnumValueOptions::MergeImpl(::google::protobuf::MessageLite& to_msg,
                      const ::google::protobuf::MessageLite& from_msg) {
   auto* const _this = static_cast<JsonEnumValueOptions*>(&to_msg);
  auto& from = static_cast<const JsonEnumValueOptions&>(from_msg);
  if constexpr (::_pbi::DebugHardenCheckHasBitConsistency()) {
    from.CheckHasBitConsistency();
  }
  ABSL_DCHECK_NE(&from, _this);
  ::uint32_t cached_has_bits = 0;
  (void)cached_has_bits;

  cached_has_bits = from._impl_._has_bits_[0];
  if (CheckHasBit(cached_has_bits, 0x00000001U)) {
    _this->_internal_set_string(from._internal_string());
  }
  _this->_impl_._has_bits_[0] |= cached_has_bits;
  _this->_internal_metadata_.MergeFrom<::google::protobuf::UnknownFieldSet>(
      from._internal_metadata_);
}

void JsonEnumValueOptions::CopyFrom(const JsonEnumValueOptions& from) {
  if (&from == this) return;
  Clear();
  MergeFrom(from);
}


void JsonEnumValueOptions::InternalSwap(JsonEnumValueOptions* PROTOBUF_RESTRICT PROTOBUF_NONNULL other) {
  using ::std::swap;
  auto* arena = GetArena();
  ABSL_DCHECK_EQ(arena, other->GetArena());
  _internal_metadata_.InternalSwap(&other->_internal_metadata_);
  swap(_impl_._has_bits_[0], other->_impl_._has_bits_[0]);
  _impl_.string_.InternalSwap(&_impl_.string_, &other->_impl_.string_, arena);
}

::google::protobuf::Metadata JsonEnumValueOptions::GetMetadata() const {
  return Super_::GetMetadataImpl(GetClassData()->full());
}
PROTOBUF_CONSTINIT PROTOBUF_EXPORT
    PROTOBUF_ATTRIBUTE_INIT_PRIORITY2 ::_pbi::ExtensionIdentifier<
        ::google::protobuf::EnumValueOptions, ::_pbi::MessageTypeTraits< ::pb::enumvalue::JsonEnumValueOptions >, 11, false>
        json(kJsonFieldNumber, &::pb::enumvalue::JsonEnumValueOptions_globals_);
}
}
namespace google {
namespace protobuf {
}
}
#include "protobuf/src_google_protobuf/port_undef.inc"
