#pragma once

#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <vector>

std::vector<uint8_t> XeniaSavePack(const std::filesystem::path& content,
                                   uint32_t title_id);
void XeniaSaveRestore(const std::filesystem::path& content,
                      const uint8_t* data, size_t size);
