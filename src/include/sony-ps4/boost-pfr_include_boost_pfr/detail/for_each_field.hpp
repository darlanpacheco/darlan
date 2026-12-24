
#ifndef BOOST_PFR_DETAIL_FOR_EACH_FIELD_HPP
#define BOOST_PFR_DETAIL_FOR_EACH_FIELD_HPP
#pragma once

#include <boost-pfr_include_boost_pfr/detail/config.hpp>

#include <boost-pfr_include_boost_pfr/detail/core.hpp>
#include <boost-pfr_include_boost_pfr/detail/fields_count.hpp>
#include <boost-pfr_include_boost_pfr/detail/for_each_field_impl.hpp>
#include <boost-pfr_include_boost_pfr/detail/make_integer_sequence.hpp>

#if !defined(BOOST_PFR_INTERFACE_UNIT)
#include <type_traits>
#include <utility>
#endif

namespace boost { namespace pfr { namespace detail {

template <class T, class F>
constexpr void for_each_field(T&& value, F&& func) {
#if BOOST_PFR_USE_CPP26
    using no_ref = std::remove_reference_t<T>;
    if constexpr (std::is_aggregate_v<no_ref> || std::is_bounded_array_v<no_ref>) {
        auto &&[... members] = value;
        ::boost::pfr::detail::for_each_field_impl(value,
                                                  std::forward<F>(func),
                                                  std::make_index_sequence<sizeof...(members)>{},
                                                  std::is_rvalue_reference<T &&>{});
    } else {
        ::boost::pfr::detail::for_each_field_impl(value,
                                                  std::forward<F>(func),
                                                  std::make_index_sequence<1>{},
                                                  std::is_rvalue_reference<T &&>{});
    }
#else
    constexpr std::size_t fields_count_val = boost::pfr::detail::fields_count<std::remove_reference_t<T>>();

    ::boost::pfr::detail::for_each_field_dispatcher(
        value,
        [&func](auto&& t) mutable {
            constexpr std::size_t fields_count_val_in_lambda
                = boost::pfr::detail::fields_count<std::remove_reference_t<T>>();

            ::boost::pfr::detail::for_each_field_impl(
                t,
                std::forward<F>(func),
                detail::make_index_sequence<fields_count_val_in_lambda>{},
                std::is_rvalue_reference<T&&>{}
            );
        },
        detail::make_index_sequence<fields_count_val>{}
    );
#endif
}

}}}


#endif
