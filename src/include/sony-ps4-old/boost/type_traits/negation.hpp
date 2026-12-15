
#ifndef BOOST_TT_NEGATION_HPP_INCLUDED
#define BOOST_TT_NEGATION_HPP_INCLUDED

#include <boost/type_traits/integral_constant.hpp>

namespace boost {

template<class T>
struct negation
    : integral_constant<bool, !bool(T::value)> { };

}

#endif
