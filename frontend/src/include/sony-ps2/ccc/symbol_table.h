
#pragma once

#include <atomic>

#include "symbol_database.h"

namespace ccc {


enum SymbolTableFormat {
	MDEBUG = 0,
	SYMTAB = 1,
	SNDLL  = 2
};

struct SymbolTableFormatInfo {
	SymbolTableFormat format;
	const char* format_name;
	const char* section_name;
};

extern const std::vector<SymbolTableFormatInfo> SYMBOL_TABLE_FORMATS;

const SymbolTableFormatInfo* symbol_table_format_from_enum(SymbolTableFormat format);
const SymbolTableFormatInfo* symbol_table_format_from_name(const char* format_name);
const SymbolTableFormatInfo* symbol_table_format_from_section(const char* section_name);

enum SymbolPrintFlags {
	PRINT_LOCALS = 1 << 0,
	PRINT_PROCEDURE_DESCRIPTORS = 1 << 1,
	PRINT_EXTERNALS = 1 << 2
};

class SymbolTable {
public:
	virtual ~SymbolTable() {}
	
	virtual const char* name() const = 0;
	
	virtual Result<void> import(
		SymbolDatabase& database,
		const SymbolGroup& group,
		u32 importer_flags,
		DemanglerFunctions demangler,
		const std::atomic_bool* interrupt) const = 0;
	
	virtual Result<void> print_headers(FILE* out) const = 0;
	
	virtual Result<void> print_symbols(FILE* out, u32 flags) const = 0;
};

struct ElfSection;
struct ElfFile;

Result<std::unique_ptr<SymbolTable>> create_elf_symbol_table(
	const ElfSection& section, const ElfFile& elf, SymbolTableFormat format);

Result<ModuleHandle> import_symbol_tables(
	SymbolDatabase& database,
	const std::vector<std::unique_ptr<SymbolTable>>& symbol_tables,
	std::string module_name,
	Address base_address,
	u32 importer_flags,
	DemanglerFunctions demangler,
	const std::atomic_bool* interrupt);

class MdebugSymbolTable : public SymbolTable {
public:
	MdebugSymbolTable(std::span<const u8> image, s32 section_offset);
	
	const char* name() const override;
	
	Result<void> import(
		SymbolDatabase& database,
		const SymbolGroup& group,
		u32 importer_flags,
		DemanglerFunctions demangler,
		const std::atomic_bool* interrupt) const override;
	
	Result<void> print_headers(FILE* out) const override;
	Result<void> print_symbols(FILE* out, u32 flags) const override;
	
protected:
	std::span<const u8> m_image;
	s32 m_section_offset;
};

class SymtabSymbolTable : public SymbolTable {
public:
	SymtabSymbolTable(std::span<const u8> symtab, std::span<const u8> strtab);
	
	const char* name() const override;
	
	Result<void> import(
		SymbolDatabase& database,
		const SymbolGroup& group,
		u32 importer_flags,
		DemanglerFunctions demangler,
		const std::atomic_bool* interrupt) const override;
	
	Result<void> print_headers(FILE* out) const override;
	Result<void> print_symbols(FILE* out, u32 flags) const override;
	
protected:
	std::span<const u8> m_symtab;
	std::span<const u8> m_strtab;
};

struct SNDLLFile;

class SNDLLSymbolTable : public SymbolTable {
public:
	SNDLLSymbolTable(std::shared_ptr<SNDLLFile> sndll);
	
	const char* name() const override;
	
	Result<void> import(
		SymbolDatabase& database,
		const SymbolGroup& group,
		u32 importer_flags,
		DemanglerFunctions demangler,
		const std::atomic_bool* interrupt) const override;
	
	Result<void> print_headers(FILE* out) const override;
	Result<void> print_symbols(FILE* out, u32 flags) const override;
	
protected:
	std::shared_ptr<SNDLLFile> m_sndll;
};

class ElfSectionHeadersSymbolTable : public SymbolTable {
public:
	ElfSectionHeadersSymbolTable(const ElfFile& elf);
	
	const char* name() const override;
	
	Result<void> import(
		SymbolDatabase& database,
		const SymbolGroup& group,
		u32 importer_flags,
		DemanglerFunctions demangler,
		const std::atomic_bool* interrupt) const override;
	
	Result<void> print_headers(FILE* out) const override;
	Result<void> print_symbols(FILE* out, u32 flags) const override;
protected:
	const ElfFile& m_elf;
};

}
