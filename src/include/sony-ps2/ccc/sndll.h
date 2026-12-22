
#pragma once

#include "symbol_database.h"

namespace ccc {

enum class SNDLLType {
	SNDATA_SECTION,
	DYNAMIC_LIBRARY
};

enum SNDLLVersion {
	SNDLL_V1,
	SNDLL_V2
};

enum SNDLLSymbolType : u8 {
	SNDLL_NIL = 0,
	SNDLL_EXTERNAL = 1,
	SNDLL_RELATIVE = 2,
	SNDLL_WEAK = 3,
	SNDLL_ABSOLUTE = 4
};

struct SNDLLSymbol {
	SNDLLSymbolType type = SNDLL_NIL;
	u32 value = 0;
	std::string string;
};

struct SNDLLFile {
	Address address;
	SNDLLType type;
	SNDLLVersion version;
	std::string elf_path;
	std::vector<SNDLLSymbol> symbols;
};

Result<SNDLLFile> parse_sndll_file(std::span<const u8> image, Address address, SNDLLType type);

Result<void> import_sndll_symbols(
	SymbolDatabase& database,
	const SNDLLFile& sndll,
	const SymbolGroup& group,
	u32 importer_flags,
	DemanglerFunctions demangler);

void print_sndll_symbols(FILE* out, const SNDLLFile& sndll);

}
