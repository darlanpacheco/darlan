
#ifndef BOOST_TYPE_TRAITS_IS_FLOAT_HPP_INCLUDED
#define BOOST_TYPE_TRAITS_IS_FLOAT_HPP_INCLUDED

#include <boost/type_traits/is_floating_point.hpp>

namespace boost {

   template <class T> struct is_float : public is_floating_point<T> {};
}

#endif
