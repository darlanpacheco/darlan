
#pragma once

#include "common/common_types.h"
#include "shader_recompiler/frontend_maxwell/opcodes.h"

namespace Shader::Maxwell {

[[nodiscard]] Opcode Decode(u64 insn);

}
