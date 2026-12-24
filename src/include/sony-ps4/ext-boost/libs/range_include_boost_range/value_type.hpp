
#ifndef BOOST_RANGE_VALUE_TYPE_HPP
#define BOOST_RANGE_VALUE_TYPE_HPP

#if defined(_MSC_VER)
# pragma once
#endif

#include <ext-boost/libs/range_include_boost_range/config.hpp>
#include <ext-boost/libs/range_include_boost_range/iterator.hpp>

#include <ext-boost/libs/iterator_include_boost_iterator/iterator_traits.hpp>

namespace boost
{
    template< class T >
    struct range_value : iterator_value< typename range_iterator<T>::type >
    { };
}

#endif
