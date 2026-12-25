

#ifndef BOOST_PFR_TUPLE_SIZE_HPP
#define BOOST_PFR_TUPLE_SIZE_HPP
#pragma once

#include <boost-pfr_include_boost_pfr/detail/config.hpp>

#if !defined(BOOST_USE_MODULES) || defined(BOOST_PFR_INTERFACE_UNIT)

#include <boost-pfr_include_boost_pfr/detail/sequence_tuple.hpp>
#include <boost-pfr_include_boost_pfr/detail/fields_count.hpp>

#if !defined(BOOST_PFR_INTERFACE_UNIT)
#include <type_traits>
#include <utility>
#endif

namespace boost { namespace pfr {

BOOST_PFR_BEGIN_MODULE_EXPORT

template <class T>
using tuple_size = detail::size_t_< boost::pfr::detail::fields_count<T>() >;


template <class T>
constexpr std::size_t tuple_size_v = tuple_size<T>::value;

BOOST_PFR_END_MODULE_EXPORT

}}

#endif

#endif
