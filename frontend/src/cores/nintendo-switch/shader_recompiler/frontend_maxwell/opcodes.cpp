
#include <array>
#include <string_view>

#include "shader_recompiler/exception.h"
#include "shader_recompiler/frontend_maxwell/opcodes.h"

namespace Shader::Maxwell {

const char* NameOf(Opcode opcode) {
    constexpr const char* NAME_TABLE[] = {
#define INST(name, cute, encode) cute,
#include "shader_recompiler/frontend_maxwell/maxwell.inc"
#undef INST
    };
    if (size_t(opcode) >= sizeof(NAME_TABLE) / sizeof(NAME_TABLE[0]))
        throw InvalidArgument("Invalid opcode with raw value {}", int(opcode));
    return NAME_TABLE[size_t(opcode)];
}

}
