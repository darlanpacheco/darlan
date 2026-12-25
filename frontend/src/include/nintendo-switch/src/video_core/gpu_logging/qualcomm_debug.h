
#pragma once

#include <string>

namespace GPU::Logging::Qualcomm {

class QualcommDebugger {
public:
    static void Initialize();

    static std::string GetDebugInfo();

private:
    static bool is_initialized;
};

}
