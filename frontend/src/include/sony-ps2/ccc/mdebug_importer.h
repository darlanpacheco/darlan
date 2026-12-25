
#pragma once

#include <atomic>

#include "mdebug_analysis.h"
#include "mdebug_section.h"
#include "symbol_database.h"

namespace ccc::mdebug {

Result<void> import_symbol_table(
	SymbolDatabase& database,
	std::span<const u8> elf,
	s32 section_offset,
	const SymbolGroup& group,
	u32 importer_flags,
	const DemanglerFunctions& demangler,
	const std::atomic_bool* interrupt);
Result<void> import_files(SymbolDatabase& database, const AnalysisContext& context, const std::atomic_bool* interrupt);
Result<void> import_file(SymbolDatabase& database, const mdebug::File& input, const AnalysisContext& context);

void fill_in_pointers_to_member_function_definitions(SymbolDatabase& database);

}
