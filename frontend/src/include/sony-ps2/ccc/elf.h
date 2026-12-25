
#pragma once

#include "symbol_database.h"

namespace ccc {

enum class ElfIdentClass : u8 {
	B32 = 0x1,
	B64 = 0x2
};

CCC_PACKED_STRUCT(ElfIdentHeader,
	u32 magic;
	ElfIdentClass e_class;
	u8 endianess;
	u8 version;
	u8 os_abi;
	u8 abi_version;
	u8 pad[7];
)

enum class ElfFileType : u16 {
	NONE   = 0x00,
	REL    = 0x01,
	EXEC   = 0x02,
	DYN    = 0x03,
	CORE   = 0x04,
	LOOS   = 0xfe00,
	HIOS   = 0xfeff,
	LOPROC = 0xff00,
	HIPROC = 0xffff
};

enum class ElfMachine : u16 {
	MIPS = 0x08
};

CCC_PACKED_STRUCT(ElfFileHeader,
	ElfFileType type;
	ElfMachine machine;
	u32 version;
	u32 entry;
	u32 phoff;
	u32 shoff;
	u32 flags;
	u16 ehsize;
	u16 phentsize;
	u16 phnum;
	u16 shentsize;
	u16 shnum;
	u16 shstrndx;
)

enum class ElfSectionType : u32 {
	NULL_SECTION = 0x0,
	PROGBITS = 0x1,
	SYMTAB = 0x2,
	STRTAB = 0x3,
	RELA = 0x4,
	HASH = 0x5,
	DYNAMIC = 0x6,
	NOTE = 0x7,
	NOBITS = 0x8,
	REL = 0x9,
	SHLIB = 0xa,
	DYNSYM = 0xb,
	INIT_ARRAY = 0xe,
	FINI_ARRAY = 0xf,
	PREINIT_ARRAY = 0x10,
	GROUP = 0x11,
	SYMTAB_SHNDX = 0x12,
	NUM = 0x13,
	LOOS = 0x60000000,
	MIPS_DEBUG = 0x70000005
};

CCC_PACKED_STRUCT(ElfSectionHeader,
	u32 name;
	ElfSectionType type;
	u32 flags;
	u32 addr;
	u32 offset;
	u32 size;
	u32 link;
	u32 info;
	u32 addralign;
	u32 entsize;
)

struct ElfSection {
	std::string name;
	ElfSectionHeader header;
};

CCC_PACKED_STRUCT(ElfProgramHeader,
	u32 type;
	u32 offset;
	u32 vaddr;
	u32 paddr;
	u32 filesz;
	u32 memsz;
	u32 flags;
	u32 align;
)

struct ElfFile {
	ElfFileHeader file_header;
	std::vector<u8> image;
	std::vector<ElfSection> sections;
	std::vector<ElfProgramHeader> segments;
	
	static Result<ElfFile> parse(std::vector<u8> image);
	
	Result<void> create_section_symbols(SymbolDatabase& database, const SymbolGroup& group) const;
	
	const ElfSection* lookup_section(const char* name) const;
	std::optional<u32> file_offset_to_virtual_address(u32 file_offset) const;
	
	const ElfProgramHeader* entry_point_segment() const;
	
	std::optional<std::span<const u8>> get_virtual(u32 address, u32 size) const;
	
	bool copy_virtual(u8* dest, u32 address, u32 size) const;
	
	template <typename T>
	std::optional<T> get_object_virtual(u32 address) const
	{
		std::optional<std::span<const u8>> result = get_virtual(address, sizeof(T));
		if(!result.has_value()) {
			return std::nullopt;
		}
		
		return *(T*) result->data();
	}
	
	template <typename T>
	std::optional<std::span<const T>> get_array_virtual(u32 address, u32 element_count) const
	{
		std::optional<std::span<const u8>> result = get_virtual(address, element_count * sizeof(T));
		if(!result.has_value()) {
			return std::nullopt;
		}
		
		return std::span<const T>((T*) result->data(), (T*) (result->data() + result->size()));
	}
};

}
