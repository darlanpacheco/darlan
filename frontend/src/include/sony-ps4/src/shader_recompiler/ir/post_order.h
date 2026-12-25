
#pragma once

#include "shader_recompiler/ir/abstract_syntax_list.h"
#include "shader_recompiler/ir/basic_block.h"

namespace Shader::IR {

BlockList PostOrder(Block* const first_block);

}
