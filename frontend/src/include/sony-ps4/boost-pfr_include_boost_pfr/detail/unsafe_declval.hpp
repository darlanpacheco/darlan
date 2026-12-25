
#ifndef BOOST_PFR_DETAIL_UNSAFE_DECLVAL_HPP
#define BOOST_PFR_DETAIL_UNSAFE_DECLVAL_HPP
#pragma once

#include <boost-pfr_include_boost_pfr/detail/config.hpp>

#if !defined(BOOST_PFR_INTERFACE_UNIT)
#include <type_traits>
#endif

namespace boost { namespace pfr { namespace detail {

void report_if_you_see_link_error_with_this_function() noexcept;

template <class T>
constexpr T unsafe_declval() noexcept {
    report_if_you_see_link_error_with_this_function();

#ifdef BOOST_PFR_USE_LEGACY_UNSAFE_DECLVAL_IMPLEMENTATION
    typename std::remove_reference<T>::type* ptr = nullptr;
    ptr += 42;
    return static_cast<T>(*ptr);
#else
    using func_ptr_t = T(*)();
    func_ptr_t ptr = nullptr;
    return ptr();
#endif
}

}}}


#endif

