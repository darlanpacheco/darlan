
#ifndef BOOST_TT_IS_UNSCOPED_ENUM_HPP_INCLUDED
#define BOOST_TT_IS_UNSCOPED_ENUM_HPP_INCLUDED

#include <boost/type_traits/conjunction.hpp>
#include <boost/type_traits/is_enum.hpp>
#include <boost/type_traits/is_convertible.hpp>

namespace boost {

template<class T>
struct is_unscoped_enum
    : conjunction<is_enum<T>, is_convertible<T, int> >::type { };

}

#endif
