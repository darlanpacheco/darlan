

#ifndef BOOST_TT_IS_FUNCTION_HPP_INCLUDED
#define BOOST_TT_IS_FUNCTION_HPP_INCLUDED

#include <boost/type_traits/detail/config.hpp>
#include <boost/config/workaround.hpp>

#ifdef BOOST_TT_HAS_ACCURATE_IS_FUNCTION

#include <boost/type_traits/detail/is_function_cxx_11.hpp>

#else

#include <boost/type_traits/detail/is_function_cxx_03.hpp>

#endif

#endif
