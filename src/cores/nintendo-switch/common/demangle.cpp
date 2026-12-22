

#include <string>
#include <cstdlib>
#include <string_view>
#include <cxxabi.h>
#include "common/demangle.h"

static bool IsItanium(std::string_view name) {
    auto const pos = name.find_first_not_of('_');
    return pos > 0 && pos <= 4 && pos < name.size() && name[pos] == 'Z';
}

namespace Common {
std::string DemangleSymbol(const std::string& mangled) {
    if (mangled.size() > 0) {
        if (IsItanium(mangled)) {
            int status;
            if (char* p = abi::__cxa_demangle(mangled.c_str(), NULL, NULL, &status); p != nullptr) {
                std::string ret = std::string{p};
                std::free(p);
                return ret;
            }
        }
        return mangled;
    }
    return std::string{};
}
}
