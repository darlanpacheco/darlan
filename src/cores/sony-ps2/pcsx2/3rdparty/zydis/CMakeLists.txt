add_library(zydis
	dependencies/zycore/src/Allocator.c
	dependencies/zycore/src/ArgParse.c
	dependencies/zycore/src/Bitset.c
	dependencies/zycore/src/Format.c
	dependencies/zycore/src/List.c
	dependencies/zycore/src/String.c
	dependencies/zycore/src/Vector.c
	dependencies/zycore/src/Zycore.c
	dependencies/zycore/src/API/Memory.c
	dependencies/zycore/src/API/Process.c
	dependencies/zycore/src/API/Synchronization.c
	dependencies/zycore/src/API/Terminal.c
	dependencies/zycore/src/API/Thread.c
	src/Decoder.c
	src/DecoderData.c
	src/Disassembler.c
	src/Encoder.c
	src/EncoderData.c
	src/FormatterATT.c
	src/FormatterBase.c
	src/FormatterBuffer.c
	src/Formatter.c
	src/FormatterIntel.c
	src/MetaInfo.c
	src/Mnemonic.c
	src/Register.c
	src/Segment.c
	src/SharedData.c
	src/String.c
	src/Utils.c
	src/Zydis.c
)

target_compile_definitions(zydis PUBLIC
	ZYCORE_STATIC_BUILD
	ZYDIS_STATIC_BUILD
)

target_include_directories(zydis PUBLIC
	${CMAKE_CURRENT_SOURCE_DIR}/dependencies/zycore/include
	${CMAKE_CURRENT_SOURCE_DIR}/include
)

target_include_directories(zydis PRIVATE
	${CMAKE_CURRENT_SOURCE_DIR}/dependencies/zycore/src
	${CMAKE_CURRENT_SOURCE_DIR}/src
)

