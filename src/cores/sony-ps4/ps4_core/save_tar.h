#pragma once

#include <string>
#include <vector>

#include "common/types.h"

std::vector<u8> Ps4SavePack(const std::string& serial);
void Ps4SaveRestore(const u8* data, size_t size, const std::string& serial);
