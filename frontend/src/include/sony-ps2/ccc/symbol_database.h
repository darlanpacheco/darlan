
#pragma once

#include <map>
#include <atomic>
#include <variant>

#include "util.h"

namespace ccc {

#define CCC_FOR_EACH_SYMBOL_TYPE_DO_X \
	CCC_X(DataType, data_types) \
	CCC_X(Function, functions) \
	CCC_X(GlobalVariable, global_variables) \
	CCC_X(Label, labels) \
	CCC_X(LocalVariable, local_variables) \
	CCC_X(Module, modules) \
	CCC_X(ParameterVariable, parameter_variables) \
	CCC_X(Section, sections) \
	CCC_X(SourceFile, source_files) \
	CCC_X(SymbolSource, symbol_sources)

enum SymbolDescriptor {
	DATA_TYPE          = 1 << 0,
	FUNCTION           = 1 << 1,
	GLOBAL_VARIABLE    = 1 << 2,
	LABEL              = 1 << 3,
	LOCAL_VARIABLE     = 1 << 4,
	MODULE             = 1 << 5,
	PARAMETER_VARIABLE = 1 << 6,
	SECTION            = 1 << 7,
	SOURCE_FILE        = 1 << 8,
	SYMBOL_SOURCE      = 1 << 9
};

enum {
	ALL_SYMBOL_TYPES = 0xffff
};

#define CCC_X(SymbolType, symbol_list) class SymbolType;
CCC_FOR_EACH_SYMBOL_TYPE_DO_X
#undef CCC_X

class SymbolDatabase;

template <typename SymbolType>
struct SymbolHandle {
	u32 value = (u32) -1;
	
	SymbolHandle() {}
	SymbolHandle(u32 v) : value(v) {}
	SymbolHandle(const SymbolType* symbol)
		: value(symbol ? symbol->handle().value : (u32) -1) {}
	
	bool valid() const { return value != (u32) -1; }
	
	friend auto operator<=>(const SymbolHandle& lhs, const SymbolHandle& rhs) = default;
};

#define CCC_X(SymbolType, symbol_list) using SymbolType##Handle = SymbolHandle<SymbolType>;
CCC_FOR_EACH_SYMBOL_TYPE_DO_X
#undef CCC_X

enum SymbolFlag {
	NO_SYMBOL_FLAGS = 0,
	WITH_ADDRESS_MAP = 1 << 0,
	WITH_NAME_MAP = 1 << 1,
	NAME_NEEDS_DEMANGLING = 1 << 2
};

template <typename SymbolType>
class SymbolList {
public:
	SymbolType* symbol_from_handle(SymbolHandle<SymbolType> handle);
	const SymbolType* symbol_from_handle(SymbolHandle<SymbolType> handle) const;
	
	std::vector<SymbolType*> symbols_from_handles(const std::vector<SymbolHandle<SymbolType>>& handles);
	std::vector<const SymbolType*> symbols_from_handles(const std::vector<SymbolHandle<SymbolType>>& handles) const;
	std::vector<SymbolType*> optional_symbols_from_handles(const std::optional<std::vector<SymbolHandle<SymbolType>>>& handles);
	std::vector<const SymbolType*> optional_symbols_from_handles(const std::optional<std::vector<SymbolHandle<SymbolType>>>& handles) const;
	
	using Iterator = typename std::vector<SymbolType>::iterator;
	using ConstIterator = typename std::vector<SymbolType>::const_iterator;
	
	Iterator begin();
	ConstIterator begin() const;
	Iterator end();
	ConstIterator end() const;
	
	using AddressToHandleMap = std::multimap<u32, SymbolHandle<SymbolType>>;
	using NameToHandleMap = std::multimap<std::string, SymbolHandle<SymbolType>>;
	
	template <typename Iterator>
	class Iterators {
	public:
		Iterators(Iterator b, Iterator e)
			: m_begin(b), m_end(e) {}
		Iterator begin() const { return m_begin; }
		Iterator end() const { return m_end; }
	protected:
		Iterator m_begin;
		Iterator m_end;
	};
	
	using AddressToHandleMapIterators = Iterators<typename AddressToHandleMap::const_iterator>;
	using NameToHandleMapIterators = Iterators<typename NameToHandleMap::const_iterator>;
	
	AddressToHandleMapIterators handles_from_starting_address(Address address) const;
	AddressToHandleMapIterators handles_from_address_range(AddressRange range) const;
	SymbolHandle<SymbolType> first_handle_from_starting_address(Address address) const;
	SymbolHandle<SymbolType> first_handle_after_address(Address address) const;
	
	NameToHandleMapIterators handles_from_name(const std::string& name) const;
	SymbolHandle<SymbolType> first_handle_from_name(const std::string& name) const;
	
	SymbolType* symbol_overlapping_address(Address address);
	const SymbolType* symbol_overlapping_address(Address address) const;
	
	s32 index_from_handle(SymbolHandle<SymbolType> handle) const;
	
	SymbolType& symbol_from_index(s32 index);
	const SymbolType& symbol_from_index(s32 index) const;
	
	bool empty() const;
	
	s32 size() const;
	
	Result<SymbolType*> create_symbol(
		std::string name, Address address, SymbolSourceHandle source, const Module* module_symbol = nullptr);
	
	Result<SymbolType*> create_symbol(
		std::string name, SymbolSourceHandle source, const Module* module_symbol = nullptr);
	
	Result<SymbolType*> create_symbol(
		std::string name,
		SymbolSourceHandle source,
		const Module* module_symbol,
		Address address,
		u32 importer_flags,
		DemanglerFunctions demangler);
	
	bool move_symbol(SymbolHandle<SymbolType> handle, Address new_address);
	
	bool rename_symbol(SymbolHandle<SymbolType> handle, std::string new_name);
	
	void merge_from(SymbolList<SymbolType>& list);
	
	bool mark_symbol_for_destruction(SymbolHandle<SymbolType> handle, SymbolDatabase* database);
	
	void mark_symbols_from_source_for_destruction(SymbolSourceHandle source, SymbolDatabase* database);
	
	void mark_symbols_from_module_for_destruction(ModuleHandle module_handle, SymbolDatabase* database);
	
	void destroy_marked_symbols();
	
	void clear();
	
protected:
	size_t binary_search(SymbolHandle<SymbolType> handle) const;
	
	void link_address_map(SymbolType& symbol);
	void unlink_address_map(SymbolType& symbol);
	
	void link_name_map(SymbolType& symbol);
	void unlink_name_map(SymbolType& symbol);
	
	std::vector<SymbolType> m_symbols;
	AddressToHandleMap m_address_to_handle;
	NameToHandleMap m_name_to_handle;
	
	static std::atomic<u32> m_next_handle;
};

class Symbol {
	template <typename SymbolType>
	friend class SymbolList;
public:
	const std::string& name() const { return m_name; }
	u32 raw_handle() const { return m_handle; }
	SymbolSourceHandle source() const { return m_source; }
	ModuleHandle module_handle() const { return m_module; }
	
	Address address() const { return m_address; }
	u32 size() const { return m_size; }
	void set_size(u32 size) { m_size = size; }
	AddressRange address_range() const { return AddressRange(m_address, m_address.get_or_zero() + m_size); }
	
	ast::Node* type() { return m_type.get(); }
	const ast::Node* type() const { return m_type.get(); }
	void set_type(std::unique_ptr<ast::Node> type);
	
	u32 generation() const { return m_generation; }
	
	void invalidate_node_handles() { m_generation++; }
	
	void mark_for_destruction() { m_marked_for_destruction = true; }
	bool is_marked_for_destruction() { return m_marked_for_destruction; }
	
protected:
	void on_create() {}
	void on_destroy(SymbolDatabase* database) {}
	
	u32 m_handle = (u32) -1;
	SymbolSourceHandle m_source;
	Address m_address;
	u32 m_size = 0;
	std::string m_name;
	std::unique_ptr<ast::Node> m_type;
	u32 m_generation : 31 = 0;
	u32 m_marked_for_destruction : 1 = false;
	ModuleHandle m_module;
};


enum GlobalStorageLocation {
	NIL,
	DATA,
	BSS,
	ABS,
	SDATA,
	SBSS,
	RDATA,
	COMMON,
	SCOMMON,
	SUNDEFINED
};

const char* global_storage_location_to_string(GlobalStorageLocation location);

struct GlobalStorage {
	GlobalStorageLocation location = GlobalStorageLocation::NIL;
	
	GlobalStorage() {}
	friend auto operator<=>(const GlobalStorage& lhs, const GlobalStorage& rhs) = default;
};

struct RegisterStorage {
	s32 dbx_register_number = -1;
	bool is_by_reference;
	
	RegisterStorage() {}
	friend auto operator<=>(const RegisterStorage& lhs, const RegisterStorage& rhs) = default;
};

struct StackStorage {
	s32 stack_pointer_offset = -1;
	
	StackStorage() {}
	friend auto operator<=>(const StackStorage& lhs, const StackStorage& rhs) = default;
};

class FunctionHash {
public:
	void update(u32 instruction)
	{
		u32 opcode = instruction >> 26;
		m_hash = m_hash * 31 + opcode;
	}
	
	u32 get() const
	{
		return m_hash;
	}
	
protected:
	u32 m_hash = 0;
};


class DataType : public Symbol {
	friend SourceFile;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = DATA_TYPE;
	static constexpr const char* NAME = "Data Type";
	static constexpr const u32 FLAGS = WITH_NAME_MAP;
	
	DataTypeHandle handle() const { return m_handle; }
	
	std::vector<SourceFileHandle> files;
	const char* compare_fail_reason = nullptr;
	
	bool not_defined_in_any_translation_unit : 1 = false;
	bool only_defined_in_single_translation_unit : 1 = false;
};

class Function : public Symbol {
	friend SourceFile;
	friend SymbolList<Function>;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = FUNCTION;
	static constexpr const char* NAME = "Function";
	static constexpr const u32 FLAGS = WITH_ADDRESS_MAP | WITH_NAME_MAP | NAME_NEEDS_DEMANGLING;
	
	FunctionHandle handle() const { return m_handle; }
	SourceFileHandle source_file() const { return m_source_file; }
	
	const std::optional<std::vector<ParameterVariableHandle>>& parameter_variables() const;
	void set_parameter_variables(std::optional<std::vector<ParameterVariableHandle>> parameter_variables, SymbolDatabase& database);
	
	const std::optional<std::vector<LocalVariableHandle>>& local_variables() const;
	void set_local_variables(std::optional<std::vector<LocalVariableHandle>> local_variables, SymbolDatabase& database);
	
	const std::string& mangled_name() const;
	void set_mangled_name(std::string mangled);
	
	u32 original_hash() const;
	void set_original_hash(u32 hash);
	
	u32 current_hash() const;
	void set_current_hash(FunctionHash hash);
	
	struct LineNumberPair {
		Address address;
		s32 line_number;
	};

	struct SubSourceFile {
		Address address;
		std::string relative_path;
	};
	
	std::string relative_path;
	StorageClass storage_class;
	s32 stack_frame_size = -1;
	std::vector<LineNumberPair> line_numbers;
	std::vector<SubSourceFile> sub_source_files;
	bool is_member_function_ish = false;
	bool is_no_return = false;
	
protected:
	void on_destroy(SymbolDatabase* database);
	
	SourceFileHandle m_source_file;
	std::optional<std::vector<ParameterVariableHandle>> m_parameter_variables;
	std::optional<std::vector<LocalVariableHandle>> m_local_variables;
	
	std::string m_mangled_name;
	
	u32 m_original_hash = 0;
	u32 m_current_hash = 0;
};

class GlobalVariable : public Symbol {
	friend SourceFile;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = GLOBAL_VARIABLE;
	static constexpr const char* NAME = "Global Variable";
	static constexpr u32 FLAGS = WITH_ADDRESS_MAP | WITH_NAME_MAP | NAME_NEEDS_DEMANGLING;
	
	GlobalVariableHandle handle() const { return m_handle; }
	SourceFileHandle source_file() const { return m_source_file; };
	
	const std::string& mangled_name() const;
	void set_mangled_name(std::string mangled);
	
	GlobalStorage storage;
	StorageClass storage_class;
	
protected:
	SourceFileHandle m_source_file;
	std::string m_mangled_name;
};

class Label : public Symbol {
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = LABEL;
	static constexpr const char* NAME = "Label";
	static constexpr u32 FLAGS = WITH_ADDRESS_MAP | WITH_NAME_MAP;
	
	LabelHandle handle() const { return m_handle; }
	
	bool is_junk = false;
};

class LocalVariable : public Symbol {
	friend Function;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = LOCAL_VARIABLE;
	static constexpr const char* NAME = "Local Variable";
	static constexpr u32 FLAGS = WITH_ADDRESS_MAP;
	
	LocalVariableHandle handle() const { return m_handle; }
	FunctionHandle function() const { return m_function; };
	
	std::variant<GlobalStorage, RegisterStorage, StackStorage> storage;
	AddressRange live_range;
	
protected:
	FunctionHandle m_function;
};

class Module : public Symbol {
	friend SymbolList<Module>;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = MODULE;
	static constexpr const char* NAME = "Module";
	static constexpr u32 FLAGS = WITH_NAME_MAP;
	
	ModuleHandle handle() const { return m_handle; }
	
	bool is_irx = false;
	s32 version_major = -1;
	s32 version_minor = -1;
	
protected:
	void on_create();
};

class ParameterVariable : public Symbol {
	friend Function;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = PARAMETER_VARIABLE;
	static constexpr const char* NAME = "Parameter Variable";
	static constexpr u32 FLAGS = NO_SYMBOL_FLAGS;
	
	ParameterVariableHandle handle() const { return m_handle; }
	FunctionHandle function() const { return m_function; };
	
	std::variant<RegisterStorage, StackStorage> storage;
	
protected:
	FunctionHandle m_function;
};

class Section : public Symbol {
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = SECTION;
	static constexpr const char* NAME = "Section";
	static constexpr u32 FLAGS = WITH_ADDRESS_MAP | WITH_NAME_MAP;
	
	SectionHandle handle() const { return m_handle; }
	
	bool contains_code() const;
	
	bool contains_data() const;
};

class SourceFile : public Symbol {
	friend SymbolList<SourceFile>;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = SOURCE_FILE;
	static constexpr const char* NAME = "Source File";
	static constexpr u32 FLAGS = WITH_ADDRESS_MAP | WITH_NAME_MAP;
	
	SourceFileHandle handle() const { return m_handle; }
	const std::string& full_path() const { return name(); }
	
	const std::vector<FunctionHandle>& functions() const;
	void set_functions(std::vector<FunctionHandle> functions, SymbolDatabase& database);
	
	const std::vector<GlobalVariableHandle>& global_variables() const;
	void set_global_variables(std::vector<GlobalVariableHandle> global_variables, SymbolDatabase& database);
	
	bool functions_match() const;
	void check_functions_match(const SymbolDatabase& database);
	
	std::string working_dir;
	std::string command_line_path;
	std::map<StabsTypeNumber, DataTypeHandle> stabs_type_number_to_handle;
	std::set<std::string> toolchain_version_info;
	
protected:
	void on_destroy(SymbolDatabase* database);
	
	std::vector<FunctionHandle> m_functions;
	std::vector<GlobalVariableHandle> m_global_variables;
	bool m_functions_match = true;
};

class SymbolSource : public Symbol {
	friend SymbolList<SymbolSource>;
public:
	static constexpr const SymbolDescriptor DESCRIPTOR = SYMBOL_SOURCE;
	static constexpr const char* NAME = "Symbol Source";
	static constexpr u32 FLAGS = WITH_NAME_MAP;
	
	SymbolSourceHandle handle() const { return m_handle; }
	
protected:
	void on_create();
};

struct SymbolGroup {
	SymbolSourceHandle source;
	Module* module_symbol = nullptr;
	
	bool is_in_group(const Symbol& symbol) const;
};

class SymbolDatabase {
public:
	SymbolList<DataType> data_types;
	SymbolList<Function> functions;
	SymbolList<GlobalVariable> global_variables;
	SymbolList<Label> labels;
	SymbolList<LocalVariable> local_variables;
	SymbolList<Module> modules;
	SymbolList<ParameterVariable> parameter_variables;
	SymbolList<Section> sections;
	SymbolList<SourceFile> source_files;
	SymbolList<SymbolSource> symbol_sources;
	
	s32 symbol_count() const;
	
	const Symbol* symbol_starting_at_address(
		Address address, u32 descriptors = ALL_SYMBOL_TYPES, SymbolDescriptor* descriptor_out = nullptr) const;
	const Symbol* symbol_after_address(
		Address address, u32 descriptors = ALL_SYMBOL_TYPES, SymbolDescriptor* descriptor_out = nullptr) const;
	const Symbol* symbol_overlapping_address(
		Address address, u32 descriptors = ALL_SYMBOL_TYPES, SymbolDescriptor* descriptor_out = nullptr) const;
	
	const Symbol* symbol_with_name(
		const std::string& name, u32 descriptors = ALL_SYMBOL_TYPES, SymbolDescriptor* descriptor_out = nullptr) const;
	
	Result<SymbolSourceHandle> get_symbol_source(const std::string& name);
	
	Result<DataType*> create_data_type_if_unique(
		std::unique_ptr<ast::Node> node,
		StabsTypeNumber number,
		const char* name,
		SourceFile& source_file,
		const SymbolGroup& group);
	
	void merge_from(SymbolDatabase& database);
	
	void destroy_symbols_from_source(SymbolSourceHandle source, bool destroy_descendants);
	
	void destroy_symbols_from_module(ModuleHandle module_handle, bool destroy_descendants);
	
	void destroy_marked_symbols();
	
	void clear();
	
	template <typename Callback>
	void for_each_symbol(Callback callback) {
		#define CCC_X(SymbolType, symbol_list) \
			for(s32 i = 0; i < symbol_list.size(); i++) { \
				callback(symbol_list.symbol_from_index(i)); \
			}
		CCC_FOR_EACH_SYMBOL_TYPE_DO_X
		#undef CCC_X
	}
};

class MultiSymbolHandle {
public:
	MultiSymbolHandle();
	
	template <typename SymbolType>
	MultiSymbolHandle(const SymbolType& symbol);
	MultiSymbolHandle(SymbolDescriptor descriptor, u32 handle);
	
	bool valid() const;
	SymbolDescriptor descriptor() const;
	u32 handle() const;
	
	Symbol* lookup_symbol(SymbolDatabase& database);
	const Symbol* lookup_symbol(const SymbolDatabase& database) const;
	
	bool is_flag_set(SymbolFlag flag) const;
	bool move_symbol(Address new_address, SymbolDatabase& database) const;
	bool rename_symbol(std::string new_name, SymbolDatabase& database) const;
	bool destroy_symbol(SymbolDatabase& database, bool destroy_descendants) const;
	
	friend auto operator<=>(const MultiSymbolHandle& lhs, const MultiSymbolHandle& rhs) = default;
	
protected:
	SymbolDescriptor m_descriptor = DATA_TYPE;
	u32 m_handle = (u32) -1;
};

class NodeHandle {
	friend SymbolDatabase;
public:
	NodeHandle();
	
	NodeHandle(const ast::Node* node);
	
	template <typename SymbolType>
	NodeHandle(const SymbolType& symbol, const ast::Node* node);
	NodeHandle(SymbolDescriptor descriptor, const Symbol& symbol, const ast::Node* node);
	
	bool valid() const;
	const MultiSymbolHandle& symbol() const;
	
	const ast::Node* lookup_node(const SymbolDatabase& database) const;
	NodeHandle handle_for_child(const ast::Node* child_node) const;
	
	friend auto operator<=>(const NodeHandle& lhs, const NodeHandle& rhs) = default;
	
protected:
	MultiSymbolHandle m_symbol;
	const ast::Node* m_node = nullptr;
	u32 m_generation = 0;
};

}
