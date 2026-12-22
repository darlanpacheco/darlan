
#pragma once

namespace AmdGpu {
struct ComputeProgram;
union Regs;
}

namespace Shader {
struct Info;
}

namespace Vulkan {

class Rasterizer;

bool ExecuteShaderHLE(const Shader::Info& info, const AmdGpu::Regs& regs,
                      const AmdGpu::ComputeProgram& cs_program, Rasterizer& rasterizer);

}
