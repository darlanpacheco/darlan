

#pragma once

#include <array>

#include "common/common_types.h"

namespace Dynarmic::Common::Crypto::AES {

using State = std::array<u8, 16>;

void DecryptSingleRound(State& out_state, const State& state);
void EncryptSingleRound(State& out_state, const State& state);

void MixColumns(State& out_state, const State& state);
void InverseMixColumns(State& out_state, const State& state);

}
