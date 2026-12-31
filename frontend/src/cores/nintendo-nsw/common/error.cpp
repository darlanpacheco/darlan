

#include <cstddef>
#include <cerrno>
#include <cstring>

#include "common/error.h"

namespace Common {

template<typename T> std::string HandleStrerrorR(T r, char *err_str);
template<> std::string HandleStrerrorR(char* r, char *) { return std::string{r}; }
template<> std::string HandleStrerrorR(const char* r, char *) { return std::string{r}; }
template<> std::string HandleStrerrorR(int r, char *err_str) {
    return std::string{r != 0
        ? "(strerror_r failed to format error)"
        : err_str};
}

std::string NativeErrorToString(int e) {
    char err_str[255];
    return HandleStrerrorR(strerror_r(e, err_str, sizeof(err_str)), err_str);
}

std::string GetLastErrorMsg() {
    return NativeErrorToString(errno);
}

}
