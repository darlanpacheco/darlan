

#pragma once

#include <span>
#include <vector>

#include "common/common_types.h"

namespace Common::Compression {

[[nodiscard]] std::vector<u8> CompressDataZSTD(const u8* source, std::size_t source_size,
                                               s32 compression_level);

[[nodiscard]] std::vector<u8> CompressDataZSTDDefault(const u8* source, std::size_t source_size);

[[nodiscard]] std::vector<u8> DecompressDataZSTD(std::span<const u8> compressed);

[[nodiscard]] std::size_t DecompressDataZSTD(std::span<const u8> compressed, std::span<u8> output);

}
