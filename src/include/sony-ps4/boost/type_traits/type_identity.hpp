#ifndef BOOST_TYPE_TRAITS_TYPE_IDENTITY_HPP_INCLUDED
#define BOOST_TYPE_TRAITS_TYPE_IDENTITY_HPP_INCLUDED


#include <boost/config.hpp>

namespace boost
{

template<class T> struct type_identity
{
    typedef T type;
};

#if !defined(BOOST_NO_CXX11_TEMPLATE_ALIASES)

template <class T> using type_identity_t = typename type_identity<T>::type;

#endif


}

#endif
