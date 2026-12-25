
#include "ccc/sndll.h"

#include "ccc/importer_flags.h"

namespace ccc {

CCC_PACKED_STRUCT(SNDLLHeaderCommon,
	u32 magic;
	u32 relocations;
	u32 relocation_count;
	u32 symbols;
	u32 symbol_count;
	u32 elf_path;
	u32 load_func;
	u32 unload_func;
	u32 unknown_20;
	u32 unknown_24;
	u32 unknown_28;
	u32 file_size;
	u32 unknown_30;
)

CCC_PACKED_STRUCT(SNDLLHeaderV1,
	SNDLLHeaderCommon common;
)

CCC_PACKED_STRUCT(SNDLLHeaderV2,
	SNDLLHeaderCommon common;
	u32 unknown_34;
	u32 unknown_38;
)

CCC_PACKED_STRUCT(SNDLLRelocation,
	u32 unknown_0;
	u32 unknown_4;
	u32 unknown_8;
)

CCC_PACKED_STRUCT(SNDLLSymbolHeader,
	u32 string;
	u32 value;
	u8 unknown_8;
	u8 unknown_9;
	SNDLLSymbolType type;
	u8 processed;
)

static Result<SNDLLFile> parse_sndll_common(
	std::span<const u8> image, Address address, SNDLLType type, const SNDLLHeaderCommon& common, SNDLLVersion version);
static const char* sndll_symbol_type_to_string(SNDLLSymbolType type);

Result<SNDLLFile> parse_sndll_file(std::span<const u8> image, Address address, SNDLLType type)
{
	std::optional<u32> magic = copy_unaligned<u32>(image, 0);
	CCC_CHECK(magic.has_value(), "Failed to read SNDLL header.");
	CCC_CHECK((*magic & 0xffffff) == CCC_FOURCC("SNR\00"), "Not a SNDLL %s.", address.valid() ? "section" : "file");
	
	char version = *magic >> 24;
	switch(version) {
		case '1': {
			const SNDLLHeaderV1* header = get_unaligned<SNDLLHeaderV1>(image, 0);
			CCC_CHECK(header, "File too small to contain SNDLL V1 header.");
			return parse_sndll_common(image, address, type, header->common, SNDLL_V1);
		}
		case '2': {
			const SNDLLHeaderV2* header = get_unaligned<SNDLLHeaderV2>(image, 0);
			CCC_CHECK(header, "File too small to contain SNDLL V2 header.");
			return parse_sndll_common(image, address, type, header->common, SNDLL_V2);
		}
	}
	
	return CCC_FAILURE("Unknown SNDLL version '%c'.", version);
}

static Result<SNDLLFile> parse_sndll_common(
	std::span<const u8> image, Address address, SNDLLType type, const SNDLLHeaderCommon& common, SNDLLVersion version)
{
	SNDLLFile sndll;
	
	sndll.address = address;
	sndll.type = type;
	sndll.version = version;
	
	if(common.elf_path) {
		std::optional<std::string_view> elf_path = get_string(image, common.elf_path);
		CCC_CHECK(elf_path.has_value(), "SNDLL header has invalid ELF path field.");
		sndll.elf_path = *elf_path;
	}
	
	CCC_CHECK(common.symbol_count < (32 * 1024 * 1024) / sizeof(SNDLLSymbol), "SNDLL symbol count is too high.");
	sndll.symbols.reserve(common.symbol_count);
	
	for(u32 i = 0; i < common.symbol_count; i++) {
		u32 symbol_offset = common.symbols - address.get_or_zero() + i * sizeof(SNDLLSymbolHeader);
		const SNDLLSymbolHeader* symbol_header = get_unaligned<SNDLLSymbolHeader>(image, symbol_offset);
		CCC_CHECK(symbol_header, "SNDLL symbol out of range.");
		
		std::optional<std::string_view> string;
		if(symbol_header->string) {
			string = get_string(image, symbol_header->string - address.get_or_zero());
		}
		
		SNDLLSymbol& symbol = sndll.symbols.emplace_back();
		symbol.type = symbol_header->type;
		symbol.value = symbol_header->value;
		if(string.has_value()) {
			symbol.string = *string;
		}
	}
	
	return sndll;
}

Result<void> import_sndll_symbols(
	SymbolDatabase& database,
	const SNDLLFile& sndll,
	const SymbolGroup& group,
	u32 importer_flags,
	DemanglerFunctions demangler)
{
	for(const SNDLLSymbol& symbol : sndll.symbols) {
		if(symbol.value == 0 || symbol.string.empty()) {
			continue;
		}
		
		u32 address = symbol.value;
		if(symbol.type != SNDLL_ABSOLUTE && sndll.type == SNDLLType::DYNAMIC_LIBRARY) {
			address += sndll.address.get_or_zero();
		}
		
		if(!(importer_flags & DONT_DEDUPLICATE_SYMBOLS)) {
			if(database.functions.first_handle_from_starting_address(address).valid()) {
				continue;
			}
			
			if(database.global_variables.first_handle_from_starting_address(address).valid()) {
				continue;
			}
			
			if(database.local_variables.first_handle_from_starting_address(address).valid()) {
				continue;
			}
		}
		
		const Section* section = database.sections.symbol_overlapping_address(address);
		if(section) {
			if(section->contains_code()) {
				Result<Function*> function = database.functions.create_symbol(
					symbol.string, group.source, group.module_symbol, address, importer_flags, demangler);
				CCC_RETURN_IF_ERROR(function);
				continue;
			} else if(section->contains_data()) {
				Result<GlobalVariable*> global_variable = database.global_variables.create_symbol(
					symbol.string, group.source, group.module_symbol, address, importer_flags, demangler);
				CCC_RETURN_IF_ERROR(global_variable);
				continue;
			}
		}
		
		Result<Label*> label = database.labels.create_symbol(
			symbol.string, group.source, group.module_symbol, address, importer_flags, demangler);
		CCC_RETURN_IF_ERROR(label);
	}
	
	return Result<void>();
}

void print_sndll_symbols(FILE* out, const SNDLLFile& sndll)
{
	fprintf(out, "SNDLL SYMBOLS:\n");
	for(const SNDLLSymbol& symbol : sndll.symbols) {
		const char* type = sndll_symbol_type_to_string(symbol.type);
		const char* string = !symbol.string.empty() ? symbol.string.c_str() : "(no string)";
		fprintf(out, "%8s %08x %s\n", type, symbol.value, string);
	}
}

static const char* sndll_symbol_type_to_string(SNDLLSymbolType type)
{
	switch(type) {
		case SNDLL_NIL: return "NIL";
		case SNDLL_EXTERNAL: return "EXTERNAL";
		case SNDLL_RELATIVE: return "RELATIVE";
		case SNDLL_WEAK: return "WEAK";
		case SNDLL_ABSOLUTE: return "ABSOLUTE";
	}
	return "invalid";
}

}
