
#pragma once

#include <array>
#include <span>
#include <vector>

#include "common/types.h"

namespace Core::Net::P2P {

struct P2PKey {
    std::array<u8, 16> value{};
    bool operator==(const P2PKey&) const = default;
};

bool ProtectPayload(std::span<const u8> data, bool encrypt, bool sign, const P2PKey& key,
                    std::vector<u8>& output);

bool UnprotectPayload(std::span<const u8> data, bool encrypt, bool sign, const P2PKey& key,
                      std::vector<u8>& output);

std::array<u8, 4> DeriveCommunicationId(std::span<const u8, 16> value);

}
