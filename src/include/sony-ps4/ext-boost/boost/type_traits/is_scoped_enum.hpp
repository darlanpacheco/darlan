
#ifndef BOOST_TT_IS_SCOPED_ENUM_HPP_INCLUDED
#define BOOST_TT_IS_SCOPED_ENUM_HPP_INCLUDED

#include <boost/type_traits/conjunction.hpp>
#include <boost/type_traits/is_enum.hpp>
#include <boost/type_traits/is_convertible.hpp>
#include <boost/type_traits/negation.hpp>

namespace boost {

template<class T>
struct is_scoped_enum
    : conjunction<is_enum<T>, negation<is_convertible<T, int> > >::type { };

}

#endif
