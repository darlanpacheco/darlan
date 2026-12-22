
#include "ccc/mdebug_importer.h"

namespace ccc::mdebug {

static Result<void> resolve_type_names(
	SymbolDatabase& database, const SymbolGroup& group, u32 importer_flags);
static Result<void> resolve_type_name(
	ast::TypeName& type_name,
	SymbolDatabase& database,
	const SymbolGroup& group,
	u32 importer_flags);
static void compute_size_bytes(ast::Node& node, SymbolDatabase& database);
static void detect_duplicate_functions(SymbolDatabase& database, const SymbolGroup& group);
static void detect_fake_functions(SymbolDatabase& database, const std::map<u32, const mdebug::Symbol*>& external_functions, const SymbolGroup& group);
static void destroy_optimized_out_functions(
	SymbolDatabase& database, const SymbolGroup& group);

Result<void> import_symbol_table(
	SymbolDatabase& database,
	std::span<const u8> elf,
	s32 section_offset,
	const SymbolGroup& group,
	u32 importer_flags,
	const DemanglerFunctions& demangler,
	const std::atomic_bool* interrupt)
{
	SymbolTableReader reader;
	
	Result<void> reader_result = reader.init(elf, section_offset);
	CCC_RETURN_IF_ERROR(reader_result);
	
	Result<std::vector<mdebug::Symbol>> external_symbols = reader.parse_external_symbols();
	CCC_RETURN_IF_ERROR(external_symbols);
	
	std::map<u32, const mdebug::Symbol*> external_functions;
	std::map<std::string, const mdebug::Symbol*> external_globals;
	for(const mdebug::Symbol& external : *external_symbols) {
		if(external.symbol_type == mdebug::SymbolType::PROC) {
			external_functions[external.value] = &external;
		}
		
		if(external.symbol_type == mdebug::SymbolType::GLOBAL
			&& (external.symbol_class != mdebug::SymbolClass::UNDEFINED)) {
			external_globals[external.string] = &external;
		}
	}
	
	AnalysisContext context;
	context.reader = &reader;
	context.external_functions = &external_functions;
	context.external_globals = &external_globals;
	context.group = group;
	context.importer_flags = importer_flags;
	context.demangler = demangler;
	
	Result<void> result = import_files(database, context, interrupt);
	CCC_RETURN_IF_ERROR(result);
	
	return Result<void>();
}

Result<void> import_files(SymbolDatabase& database, const AnalysisContext& context, const std::atomic_bool* interrupt)
{
	Result<s32> file_count = context.reader->file_count();
	CCC_RETURN_IF_ERROR(file_count);
	
	for(s32 i = 0; i < *file_count; i++) {
		if(interrupt && *interrupt) {
			return CCC_FAILURE("Operation interrupted by user.");
		}
		
		Result<mdebug::File> file = context.reader->parse_file(i);
		CCC_RETURN_IF_ERROR(file);
		
		Result<void> result = import_file(database, *file, context);
		CCC_RETURN_IF_ERROR(result);
	}
	
	for(DataType& data_type : database.data_types) {
		if(context.group.is_in_group(data_type) && data_type.files.size() == 1) {
			data_type.only_defined_in_single_translation_unit = true;
		}
	}
	
	Result<void> type_name_result = resolve_type_names(database, context.group, context.importer_flags);
	CCC_RETURN_IF_ERROR(type_name_result);
	
	database.for_each_symbol([&](ccc::Symbol& symbol) {
		if(context.group.is_in_group(symbol) && symbol.type()) {
			compute_size_bytes(*symbol.type(), database);
		}
	});
	
	for(GlobalVariable& global_variable : database.global_variables) {
		if(global_variable.type() && global_variable.type()->size_bytes > -1) {
			global_variable.set_size((u32) global_variable.type()->size_bytes);
		}
	}
	
	for(LocalVariable& local_variable : database.local_variables) {
		bool is_static_local = std::holds_alternative<GlobalStorage>(local_variable.storage);
		if(is_static_local && local_variable.type() && local_variable.type()->size_bytes > -1) {
			local_variable.set_size((u32) local_variable.type()->size_bytes);
		}
	}
	
	if(context.importer_flags & UNIQUE_FUNCTIONS) {
		detect_duplicate_functions(database, context.group);
	}
	
	if(context.external_functions) {
		detect_fake_functions(database, *context.external_functions, context.group);
	}
	
	if(context.importer_flags & NO_OPTIMIZED_OUT_FUNCTIONS) {
		destroy_optimized_out_functions(database, context.group);
	}
	
	return Result<void>();
}

Result<void> import_file(SymbolDatabase& database, const mdebug::File& input, const AnalysisContext& context)
{
	u32 importer_flags_for_this_file = context.importer_flags;
	Result<std::vector<ParsedSymbol>> symbols = parse_symbols(input.symbols, importer_flags_for_this_file);
	CCC_RETURN_IF_ERROR(symbols);
	
	std::map<StabsTypeNumber, const StabsType*> stabs_types;
	for(const ParsedSymbol& symbol : *symbols) {
		if(symbol.type == ParsedSymbolType::NAME_COLON_TYPE) {
			symbol.name_colon_type.type->enumerate_numbered_types(stabs_types);
		}
	}
	
	Result<SourceFile*> source_file = database.source_files.create_symbol(
		input.full_path, input.address, context.group.source, context.group.module_symbol);
	CCC_RETURN_IF_ERROR(source_file);
	
	(*source_file)->working_dir = input.working_dir;
	(*source_file)->command_line_path = input.command_line_path;
	
	for(const mdebug::Symbol& symbol : input.symbols) {
		if(symbol.symbol_class == mdebug::SymbolClass::INFO && strcmp(symbol.string, "@stabs") != 0) {
			(*source_file)->toolchain_version_info.emplace(symbol.string);
		}
	}
	
	StabsToAstState stabs_to_ast_state;
	stabs_to_ast_state.file_handle = (*source_file)->handle().value;
	stabs_to_ast_state.stabs_types = &stabs_types;
	stabs_to_ast_state.importer_flags = importer_flags_for_this_file;
	stabs_to_ast_state.demangler = context.demangler;
	
	LocalSymbolTableAnalyser analyser(database, stabs_to_ast_state, context, **source_file);
	for(const ParsedSymbol& symbol : *symbols) {
		if(symbol.duplicate) {
			continue;
		}
		
		switch(symbol.type) {
			case ParsedSymbolType::NAME_COLON_TYPE: {
				switch(symbol.name_colon_type.descriptor) {
					case StabsSymbolDescriptor::LOCAL_FUNCTION:
					case StabsSymbolDescriptor::GLOBAL_FUNCTION: {
						const char* name = symbol.name_colon_type.name.c_str();
						const StabsType& type = *symbol.name_colon_type.type.get();
						Result<void> result = analyser.function(name, type, symbol.raw->value);
						CCC_RETURN_IF_ERROR(result);
						break;
					}
					case StabsSymbolDescriptor::REFERENCE_PARAMETER_A:
					case StabsSymbolDescriptor::REGISTER_PARAMETER:
					case StabsSymbolDescriptor::VALUE_PARAMETER:
					case StabsSymbolDescriptor::REFERENCE_PARAMETER_V: {
						const char* name = symbol.name_colon_type.name.c_str();
						const StabsType& type = *symbol.name_colon_type.type.get();
						bool is_stack_variable = symbol.name_colon_type.descriptor == StabsSymbolDescriptor::VALUE_PARAMETER;
						bool is_by_reference = symbol.name_colon_type.descriptor == StabsSymbolDescriptor::REFERENCE_PARAMETER_A
							|| symbol.name_colon_type.descriptor == StabsSymbolDescriptor::REFERENCE_PARAMETER_V;
						
						Result<void> result = analyser.parameter(name, type, is_stack_variable, symbol.raw->value, is_by_reference);
						CCC_RETURN_IF_ERROR(result);
						break;
					}
					case StabsSymbolDescriptor::REGISTER_VARIABLE:
					case StabsSymbolDescriptor::LOCAL_VARIABLE:
					case StabsSymbolDescriptor::STATIC_LOCAL_VARIABLE: {
						const char* name = symbol.name_colon_type.name.c_str();
						const StabsType& type = *symbol.name_colon_type.type.get();
						Result<void> result = analyser.local_variable(
							name, type, symbol.raw->value, symbol.name_colon_type.descriptor, symbol.raw->symbol_class);
						CCC_RETURN_IF_ERROR(result);
						break;
					}
					case StabsSymbolDescriptor::GLOBAL_VARIABLE:
					case StabsSymbolDescriptor::STATIC_GLOBAL_VARIABLE: {
						const char* name = symbol.name_colon_type.name.c_str();
						u32 address = -1;
						std::optional<GlobalStorageLocation> location =
							symbol_class_to_global_variable_location(symbol.raw->symbol_class);
						if(symbol.name_colon_type.descriptor == StabsSymbolDescriptor::GLOBAL_VARIABLE) {
							if(context.external_globals) {
								auto global_symbol = context.external_globals->find(symbol.name_colon_type.name);
								if(global_symbol != context.external_globals->end()) {
									address = (u32) global_symbol->second->value;
									location = symbol_class_to_global_variable_location(global_symbol->second->symbol_class);
								}
							}
						} else {
							address = (u32) symbol.raw->value;
						}
						CCC_CHECK(location.has_value(), "Invalid global variable location.")
						const StabsType& type = *symbol.name_colon_type.type.get();
						bool is_static = symbol.name_colon_type.descriptor == StabsSymbolDescriptor::STATIC_GLOBAL_VARIABLE;
						Result<void> result = analyser.global_variable(name, address, type, is_static, *location);
						CCC_RETURN_IF_ERROR(result);
						break;
					}
					case StabsSymbolDescriptor::TYPE_NAME:
					case StabsSymbolDescriptor::ENUM_STRUCT_OR_TYPE_TAG: {
						Result<void> result = analyser.data_type(symbol);
						CCC_RETURN_IF_ERROR(result);
						break;
					}
				}
				break;
			}
			case ParsedSymbolType::SOURCE_FILE: {
				Result<void> result = analyser.source_file(symbol.raw->string, symbol.raw->value);
				CCC_RETURN_IF_ERROR(result);
				break;
			}
			case ParsedSymbolType::SUB_SOURCE_FILE: {
				Result<void> result = analyser.sub_source_file(symbol.raw->string, symbol.raw->value);
				CCC_RETURN_IF_ERROR(result);
				break;
			}
			case ParsedSymbolType::LBRAC: {
				Result<void> result = analyser.lbrac(symbol.raw->value);
				CCC_RETURN_IF_ERROR(result);
				break;
			}
			case ParsedSymbolType::RBRAC: {
				Result<void> result = analyser.rbrac(symbol.raw->value);
				CCC_RETURN_IF_ERROR(result);
				break;
			}
			case ParsedSymbolType::FUNCTION_END: {
				Result<void> result = analyser.function_end();
				CCC_RETURN_IF_ERROR(result);
				break;
			}
			case ParsedSymbolType::NON_STABS: {
				if(symbol.raw->symbol_class == mdebug::SymbolClass::TEXT) {
					if(symbol.raw->symbol_type == mdebug::SymbolType::PROC) {
						Result<void> result = analyser.procedure(symbol.raw->string, symbol.raw->value, symbol.raw->procedure_descriptor, false);
						CCC_RETURN_IF_ERROR(result);
					} else if(symbol.raw->symbol_type == mdebug::SymbolType::STATICPROC) {
						Result<void> result = analyser.procedure(symbol.raw->string, symbol.raw->value, symbol.raw->procedure_descriptor, true);
						CCC_RETURN_IF_ERROR(result);
					} else if(symbol.raw->symbol_type == mdebug::SymbolType::LABEL) {
						Result<void> result = analyser.label(symbol.raw->string, symbol.raw->value, symbol.raw->index);
						CCC_RETURN_IF_ERROR(result);
					} else if(symbol.raw->symbol_type == mdebug::SymbolType::END) {
						Result<void> result = analyser.text_end(symbol.raw->string, symbol.raw->value);
						CCC_RETURN_IF_ERROR(result);
					}
				}
				break;
			}
		}
	}
	
	Result<void> result = analyser.finish();
	CCC_RETURN_IF_ERROR(result);
	
	return Result<void>();
}

static Result<void> resolve_type_names(
	SymbolDatabase& database, const SymbolGroup& group, u32 importer_flags)
{
	Result<void> result;
	database.for_each_symbol([&](ccc::Symbol& symbol) {
		if(group.is_in_group(symbol) && symbol.type()) {
			ast::for_each_node(*symbol.type(), ast::PREORDER_TRAVERSAL, [&](ast::Node& node) {
				if(node.descriptor == ast::TYPE_NAME) {
					Result<void> type_name_result = resolve_type_name(node.as<ast::TypeName>(), database, group, importer_flags);
					if(!type_name_result.success()) {
						result = std::move(type_name_result);
					}
				}
				return ast::EXPLORE_CHILDREN;
			});
		}
	});
	return result;
}

static Result<void> resolve_type_name(
	ast::TypeName& type_name,
	SymbolDatabase& database,
	const SymbolGroup& group,
	u32 importer_flags)
{
	ast::TypeName::UnresolvedStabs* unresolved_stabs = type_name.unresolved_stabs.get();
	if(!unresolved_stabs) {
		return Result<void>();
	}
	
	if(unresolved_stabs->referenced_file_handle != (u32) -1 && unresolved_stabs->stabs_type_number.valid()) {
		const SourceFile* source_file = database.source_files.symbol_from_handle(unresolved_stabs->referenced_file_handle);
		CCC_ASSERT(source_file);
		auto handle = source_file->stabs_type_number_to_handle.find(unresolved_stabs->stabs_type_number);
		if(handle != source_file->stabs_type_number_to_handle.end()) {
			type_name.data_type_handle = handle->second.value;
			type_name.is_forward_declared = false;
			type_name.unresolved_stabs.reset();
			return Result<void>();
		}
	}
	
	if(!unresolved_stabs->type_name.empty()) {
		for(auto& name_handle : database.data_types.handles_from_name(unresolved_stabs->type_name)) {
			DataType* data_type = database.data_types.symbol_from_handle(name_handle.second);
			if(data_type && group.is_in_group(*data_type)) {
				type_name.data_type_handle = name_handle.second.value;
				type_name.is_forward_declared = true;
				type_name.unresolved_stabs.reset();
				return Result<void>();
			}
		}
	}
	
	if(type_name.source == ast::TypeNameSource::UNNAMED_THIS) {
		return Result<void>();
	}
	
	std::unique_ptr<ast::Node> forward_declared_node;
	if(unresolved_stabs->type.has_value()) {
		switch(*unresolved_stabs->type) {
			case ast::ForwardDeclaredType::STRUCT: {
				std::unique_ptr<ast::StructOrUnion> node = std::make_unique<ast::StructOrUnion>();
				node->is_struct = true;
				forward_declared_node = std::move(node);
				break;
			}
			case ast::ForwardDeclaredType::UNION: {
				std::unique_ptr<ast::StructOrUnion> node = std::make_unique<ast::StructOrUnion>();
				node->is_struct = false;
				forward_declared_node = std::move(node);
				break;
			}
			case ast::ForwardDeclaredType::ENUM: {
				std::unique_ptr<ast::Enum> node = std::make_unique<ast::Enum>();
				forward_declared_node = std::move(node);
				break;
			}
		}
	}
	
	if(forward_declared_node) {
		Result<DataType*> forward_declared_type = database.data_types.create_symbol(
			unresolved_stabs->type_name, group.source, group.module_symbol);
		CCC_RETURN_IF_ERROR(forward_declared_type);
		
		(*forward_declared_type)->set_type(std::move(forward_declared_node));
		(*forward_declared_type)->not_defined_in_any_translation_unit = true;
		
		type_name.data_type_handle = (*forward_declared_type)->handle().value;
		type_name.is_forward_declared = true;
		type_name.unresolved_stabs.reset();
		
		return Result<void>();
	}
	
	const char* error_message = "Unresolved %s type name '%s' with STABS type number (%d,%d).";
	if(importer_flags & STRICT_PARSING) {
		return CCC_FAILURE(error_message,
			ast::type_name_source_to_string(type_name.source),
			type_name.unresolved_stabs->type_name.c_str(),
			type_name.unresolved_stabs->stabs_type_number.file,
			type_name.unresolved_stabs->stabs_type_number.type);
	} else {
		CCC_WARN(error_message,
			ast::type_name_source_to_string(type_name.source),
			type_name.unresolved_stabs->type_name.c_str(),
			type_name.unresolved_stabs->stabs_type_number.file,
			type_name.unresolved_stabs->stabs_type_number.type);
	}
	
	return Result<void>();
}

static void compute_size_bytes(ast::Node& node, SymbolDatabase& database)
{
	for_each_node(node, ast::POSTORDER_TRAVERSAL, [&](ast::Node& node) {
		if(node.size_bytes > -1 || node.cannot_compute_size) {
			return ast::EXPLORE_CHILDREN;
		}
		
		node.cannot_compute_size = true;
		
		switch(node.descriptor) {
			case ast::ARRAY: {
				ast::Array& array = node.as<ast::Array>();
				if(array.element_type->size_bytes > -1) {
					array.size_bytes = array.element_type->size_bytes * array.element_count;
				}
				break;
			}
			case ast::BITFIELD: {
				break;
			}
			case ast::BUILTIN: {
				ast::BuiltIn& built_in = node.as<ast::BuiltIn>();
				built_in.size_bytes = builtin_class_size(built_in.bclass);
				break;
			}
			case ast::FUNCTION: {
				break;
			}
			case ast::ENUM: {
				node.size_bytes = 4;
				break;
			}
			case ast::ERROR_NODE: {
				break;
			}
			case ast::STRUCT_OR_UNION: {
				node.size_bytes = node.size_bits / 8;
				break;
			}
			case ast::POINTER_OR_REFERENCE: {
				node.size_bytes = 4;
				break;
			}
			case ast::POINTER_TO_DATA_MEMBER: {
				break;
			}
			case ast::TYPE_NAME: {
				ast::TypeName& type_name = node.as<ast::TypeName>();
				DataType* resolved_type = database.data_types.symbol_from_handle(type_name.data_type_handle_unless_forward_declared());
				if(resolved_type) {
					ast::Node* resolved_node = resolved_type->type();
					CCC_ASSERT(resolved_node);
					if(resolved_node->size_bytes < 0 && !resolved_node->cannot_compute_size) {
						compute_size_bytes(*resolved_node, database);
					}
					type_name.size_bytes = resolved_node->size_bytes;
				}
				break;
			}
		}
		
		if(node.size_bytes > -1) {
			node.cannot_compute_size = false;
		}
		
		return ast::EXPLORE_CHILDREN;
	});
}

static void detect_duplicate_functions(SymbolDatabase& database, const SymbolGroup& group)
{
	std::vector<FunctionHandle> duplicate_functions;
	
	for(Function& test_function : database.functions) {
		if(!test_function.address().valid() && !group.is_in_group(test_function)) {
			continue;
		}
		
		auto functions_with_same_address = database.functions.handles_from_starting_address(test_function.address());
		if(functions_with_same_address.begin() == functions_with_same_address.end()) {
			continue;
		}
		if(++functions_with_same_address.begin() == functions_with_same_address.end()) {
			continue;
		}
		
		u32 source_file_address = UINT32_MAX;
		for(SourceFile& source_file : database.source_files) {
			if(source_file.address() < test_function.address()) {
				source_file_address = std::min(source_file.address().value, source_file_address);
			}
		}
		
		if(source_file_address == UINT32_MAX) {
			continue;
		}
		
		FunctionHandle best_handle;
		u32 best_offset = UINT32_MAX;
		for(const auto& [address, handle] : functions_with_same_address) {
			ccc::Function* function = database.functions.symbol_from_handle(handle);
			if(!function || !group.is_in_group(*function) || function->mangled_name() != test_function.mangled_name()) {
				continue;
			}
			
			if(address - source_file_address < best_offset) {
				if(best_handle.valid()) {
					duplicate_functions.emplace_back(best_handle);
				}
				best_handle = function->handle();
				best_offset = address - source_file_address;
			} else {
				duplicate_functions.emplace_back(function->handle());
			}
		}
		
		for(FunctionHandle duplicate_function : duplicate_functions) {
			database.functions.move_symbol(duplicate_function, Address());
		}
		duplicate_functions.clear();
	}
}

static void detect_fake_functions(SymbolDatabase& database, const std::map<u32, const mdebug::Symbol*>& external_functions, const SymbolGroup& group)
{
	s32 fake_function_count = 0;
	for(Function& function : database.functions) {
		if(!function.address().valid() || !group.is_in_group(function)) {
			continue;
		}
		
		auto functions_with_same_address = database.functions.handles_from_starting_address(function.address());
		if(functions_with_same_address.begin() == functions_with_same_address.end()) {
			continue;
		}
		if(++functions_with_same_address.begin() == functions_with_same_address.end()) {
			continue;
		}
		
		auto external_function = external_functions.find(function.address().value);
		if(external_function == external_functions.end() || strcmp(function.mangled_name().c_str(), external_function->second->string) != 0) {
			database.functions.move_symbol(function.handle(), Address());
			
			if(fake_function_count < 10) {
				CCC_WARN("Discarding address of function symbol '%s' as it is probably incorrect.", function.mangled_name().c_str());
			} else if(fake_function_count == 10) {
				CCC_WARN("Discarding more addresses of function symbols.");
			}
			
			fake_function_count++;
		}
	}
}

static void destroy_optimized_out_functions(
	SymbolDatabase& database, const SymbolGroup& group)
{
	bool marked = false;
	
	for(Function& function : database.functions) {
		if(group.is_in_group(function) && !function.address().valid()) {
			function.mark_for_destruction();
			marked = true;
		}
	}
	
	if(marked) {
		database.destroy_marked_symbols();
	}
}

void fill_in_pointers_to_member_function_definitions(SymbolDatabase& database)
{
	for(Function& function : database.functions) {
		const std::string& qualified_name = function.name();
		std::string::size_type name_separator_pos = qualified_name.find_last_of("::");
		if(name_separator_pos == std::string::npos || name_separator_pos < 2) {
			continue;
		}
		
		std::string function_name = qualified_name.substr(name_separator_pos + 1);
		
		std::string::size_type type_separator_pos = qualified_name.find_last_of("::", name_separator_pos - 2);
		std::string type_name;
		if(type_separator_pos != std::string::npos) {
			type_name = qualified_name.substr(type_separator_pos + 1, name_separator_pos - type_separator_pos - 2);
		} else {
			type_name = qualified_name.substr(0, name_separator_pos - 1);
		}
		
		for(const auto& name_handle : database.data_types.handles_from_name(type_name)) {
			DataType* data_type = database.data_types.symbol_from_handle(name_handle.second);
			if(!data_type || !data_type->type() || data_type->type()->descriptor != ast::STRUCT_OR_UNION) {
				continue;
			}
			
			ast::StructOrUnion& struct_or_union = data_type->type()->as<ast::StructOrUnion>();
			for(std::unique_ptr<ast::Node>& declaration : struct_or_union.member_functions) {
				if(declaration->name == function_name) {
					declaration->as<ast::Function>().definition_handle = function.handle().value;
					function.is_member_function_ish = true;
					break;
				}
			}
			
			if(function.is_member_function_ish) {
				break;
			}
		}
	}
}

}
