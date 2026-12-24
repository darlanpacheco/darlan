
#ifndef BOOST_PFR_CORE_HPP
#define BOOST_PFR_CORE_HPP
#pragma once

#include <boost-pfr_include_boost_pfr/detail/config.hpp>

#if !defined(BOOST_USE_MODULES) || defined(BOOST_PFR_INTERFACE_UNIT)

#include <boost-pfr_include_boost_pfr/detail/core.hpp>

#include <boost-pfr_include_boost_pfr/detail/sequence_tuple.hpp>
#include <boost-pfr_include_boost_pfr/detail/stdtuple.hpp>
#include <boost-pfr_include_boost_pfr/detail/for_each_field.hpp>
#include <boost-pfr_include_boost_pfr/detail/make_integer_sequence.hpp>
#include <boost-pfr_include_boost_pfr/detail/tie_from_structure_tuple.hpp>

#include <boost-pfr_include_boost_pfr/tuple_size.hpp>

#if !defined(BOOST_PFR_INTERFACE_UNIT)
#include <type_traits>
#include <utility>
#endif


namespace boost { namespace pfr {

BOOST_PFR_BEGIN_MODULE_EXPORT

template <std::size_t I, class T>
constexpr decltype(auto) get(const T& val) noexcept {
#if BOOST_PFR_USE_CPP26_REFLECTION
    return detail::reference_by_index<I>(val);
#elif BOOST_PFR_USE_CPP26
    const auto& [... members] = val;
    return std::forward_like<const T &>(members...[I]);
#else
    return detail::sequence_tuple::get<I>(detail::tie_as_tuple(val));
#endif
}

template <std::size_t I, class T>
constexpr decltype(auto) get(T& val
#if !BOOST_PFR_USE_CPP17 && !BOOST_PFR_USE_CPP26
    , std::enable_if_t<std::is_assignable<T, T>::value>* = nullptr
#endif
) noexcept {
#if BOOST_PFR_USE_CPP26_REFLECTION
    return detail::reference_by_index<I>(val);
#elif BOOST_PFR_USE_CPP26
    auto& [... members] = val;
    return std::forward_like<T &>(members...[I]);
#else
    return detail::sequence_tuple::get<I>( detail::tie_as_tuple(val) );
#endif
}

#if !BOOST_PFR_USE_CPP17 && !BOOST_PFR_USE_CPP26 && !BOOST_PFR_USE_CPP26_REFLECTION
template <std::size_t I, class T>
constexpr auto get(T&, std::enable_if_t<!std::is_assignable<T, T>::value>* = nullptr) noexcept {
    static_assert(sizeof(T) && false, "====================> Boost.PFR: Calling boost::pfr::get on non const non assignable type is allowed only in C++17 and later");
    return 0;
}
#endif


template <std::size_t I, class T>
constexpr auto get(T&& val, std::enable_if_t< std::is_rvalue_reference<T&&>::value>* = nullptr) noexcept {
#if BOOST_PFR_USE_CPP26_REFLECTION
    return std::move(detail::reference_by_index<I>(val));
#elif BOOST_PFR_USE_CPP26
    auto&& [... members] = std::forward<T>(val);
    return std::move(members...[I]);
#else
    return std::move(detail::sequence_tuple::get<I>( detail::tie_as_tuple(val) ));
#endif
}


template <class U, class T>
constexpr const U& get(const T& val) noexcept {
    return detail::sequence_tuple::get_by_type_impl<const U&>( detail::tie_as_tuple(val) );
}


template <class U, class T>
constexpr U& get(T& val
#if !BOOST_PFR_USE_CPP17 && !BOOST_PFR_USE_CPP26 && !BOOST_PFR_USE_CPP26_REFLECTION
    , std::enable_if_t<std::is_assignable<T, T>::value>* = nullptr
#endif
) noexcept {
    return detail::sequence_tuple::get_by_type_impl<U&>( detail::tie_as_tuple(val) );
}

#if !BOOST_PFR_USE_CPP17 && !BOOST_PFR_USE_CPP26 && !BOOST_PFR_USE_CPP26_REFLECTION
template <class U, class T>
constexpr U& get(T&, std::enable_if_t<!std::is_assignable<T, T>::value>* = nullptr) noexcept {
    static_assert(sizeof(T) && false, "====================> Boost.PFR: Calling boost::pfr::get on non const non assignable type is allowed only in C++17 and later");
    return 0;
}
#endif


template <class U, class T>
constexpr U&& get(T&& val, std::enable_if_t< std::is_rvalue_reference<T&&>::value>* = nullptr) noexcept {
    return std::move(detail::sequence_tuple::get_by_type_impl<U&>( detail::tie_as_tuple(val) ));
}


template <std::size_t I, class T>
using tuple_element = detail::sequence_tuple::tuple_element<I, decltype( ::boost::pfr::detail::tie_as_tuple(std::declval<T&>()) ) >;


template <std::size_t I, class T>
using tuple_element_t = typename tuple_element<I, T>::type;


template <class T>
constexpr auto structure_to_tuple(const T& val) {
#if BOOST_PFR_USE_CPP26
    const auto& [... members] = val;
    return std::make_tuple(members...);
#else
    return detail::make_stdtuple_from_tietuple(
        detail::tie_as_tuple(val),
        detail::make_index_sequence< tuple_size_v<T> >()
    );
#endif
}


template <class T>
constexpr auto structure_tie(const T& val) noexcept {
#if BOOST_PFR_USE_CPP26
    const auto& [... members] = val;
    return std::tie(std::forward_like<const T &>(members)...);
#else
    return detail::make_conststdtiedtuple_from_tietuple(
        detail::tie_as_tuple(const_cast<T&>(val)),
        detail::make_index_sequence< tuple_size_v<T> >()
    );
#endif
}


template <class T>
constexpr auto structure_tie(T& val
#if !BOOST_PFR_USE_CPP17 && !BOOST_PFR_USE_CPP26 && !BOOST_PFR_USE_CPP26_REFLECTION
    , std::enable_if_t<std::is_assignable<T, T>::value>* = nullptr
#endif
) noexcept {
#if BOOST_PFR_USE_CPP26
    auto& [... members] = val;
    return std::tie(std::forward_like<T &>(members)...);
#else
    return detail::make_stdtiedtuple_from_tietuple(detail::tie_as_tuple(val),
                                                   detail::make_index_sequence<tuple_size_v<T> >());
#endif
}

#if !BOOST_PFR_USE_CPP17 && !BOOST_PFR_USE_CPP26 && !BOOST_PFR_USE_CPP26_REFLECTION
template <class T>
constexpr auto structure_tie(T&, std::enable_if_t<!std::is_assignable<T, T>::value>* = nullptr) noexcept {
    static_assert(sizeof(T) && false, "====================> Boost.PFR: Calling boost::pfr::structure_tie on non const non assignable type is allowed only in C++17 and later modes");
    return 0;
}
#endif


template <class T>
constexpr auto structure_tie(T&&, std::enable_if_t< std::is_rvalue_reference<T&&>::value>* = nullptr) noexcept {
    static_assert(sizeof(T) && false, "====================> Boost.PFR: Calling boost::pfr::structure_tie on rvalue references is forbidden");
    return 0;
}

template <class T, class F>
constexpr void for_each_field(T&& value, F&& func) {
    ::boost::pfr::detail::for_each_field(std::forward<T>(value), std::forward<F>(func));
}

template <typename... Elements>
constexpr detail::tie_from_structure_tuple<Elements...> tie_from_structure(Elements&... args) noexcept {
    return detail::tie_from_structure_tuple<Elements...>(args...);
}

BOOST_PFR_END_MODULE_EXPORT

}}

#endif

#endif
