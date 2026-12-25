
#ifndef BOOST_RANGE_EMPTY_HPP
#define BOOST_RANGE_EMPTY_HPP

#if defined(_MSC_VER)
# pragma once
#endif

#include <ext-boost/libs/range_include_boost_range/config.hpp>
#include <ext-boost/libs/range_include_boost_range/begin.hpp>
#include <ext-boost/libs/range_include_boost_range/end.hpp>

namespace boost 
{ 

    template< class T >
    inline bool empty( const T& r )
    {
        return boost::begin( r ) == boost::end( r );
    }

}


#endif
