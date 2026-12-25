

#pragma once

#include <bit>
#include <cstddef>
#include <span>
#include <utility>
#include <boost/functional/hash.hpp>

#include "common/common_types.h"
#include "common/container/unordered_map.h"
#include "dynarmic/backend_x64/xbyak.h"

namespace Dynarmic::Backend::X64 {

class BlockOfCode;

class ConstantPool final {
public:
    ConstantPool(BlockOfCode& code, size_t size) noexcept;
    Xbyak::Address GetConstant(BlockOfCode& code, const Xbyak::AddressFrame& frame, u64 lower, u64 upper = 0) noexcept;
    ::Common::unordered_map<std::pair<u64, u64>, u32, boost::hash<std::pair<u64, u64>>> constant_info;
    std::span<u128> pool;
};

}
