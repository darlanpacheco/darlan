add_library(libchdr
	src/libchdr_bitstream.c
	src/libchdr_cdrom.c
	src/libchdr_chd.c
	src/libchdr_flac.c
	src/libchdr_huffman.c
)

target_include_directories(libchdr PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(libchdr PRIVATE ZLIB::ZLIB LZMA::LZMA Zstd::Zstd)

