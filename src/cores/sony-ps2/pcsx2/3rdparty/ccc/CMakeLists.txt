cmake_minimum_required(VERSION 3.14)
project(ccc)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(ccc STATIC
	src/ccc/ast.cpp
	src/ccc/elf.cpp
	src/ccc/elf_symtab.cpp
	src/ccc/importer_flags.cpp
	src/ccc/mdebug_analysis.cpp
	src/ccc/mdebug_importer.cpp
	src/ccc/mdebug_section.cpp
	src/ccc/mdebug_symbols.cpp
	src/ccc/sndll.cpp
	src/ccc/stabs.cpp
	src/ccc/stabs_to_ast.cpp
	src/ccc/symbol_database.cpp
	src/ccc/symbol_file.cpp
	src/ccc/symbol_table.cpp
	src/ccc/util.cpp
)

target_include_directories(ccc PUBLIC src)
