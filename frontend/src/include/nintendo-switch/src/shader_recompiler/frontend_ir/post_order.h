
#pragma once

#include "shader_recompiler/frontend_ir/abstract_syntax_list.h"
#include "shader_recompiler/frontend_ir/basic_block.h"

namespace Shader::IR {

BlockList PostOrder(const AbstractSyntaxNode& root);

}
