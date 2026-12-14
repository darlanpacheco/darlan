#ifndef TOML11_LITERAL_FWD_HPP
#define TOML11_LITERAL_FWD_HPP

#include "../location.hpp"
#include "../types.hpp"
#include "../version.hpp"

namespace toml
{

namespace detail
{
::toml::value literal_internal_impl(location loc);
}

inline namespace literals
{
inline namespace toml_literals
{

::toml::value operator""_toml(const char* str, std::size_t len);

#if defined(TOML11_HAS_CHAR8_T)
::toml::value operator"" _toml(const char8_t* str, std::size_t len);
#endif

}
}
}
#endif
