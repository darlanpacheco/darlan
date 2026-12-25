#ifndef BOOST_MP11_DETAIL_MP_IS_LIST_HPP_INCLUDED
#define BOOST_MP11_DETAIL_MP_IS_LIST_HPP_INCLUDED


#include <boost/mp11/integral.hpp>

namespace boost
{
namespace mp11
{

namespace detail
{

template<class L> struct mp_is_list_impl
{
    using type = mp_false;
};

template<template<class...> class L, class... T> struct mp_is_list_impl<L<T...>>
{
    using type = mp_true;
};

}

template<class L> using mp_is_list = typename detail::mp_is_list_impl<L>::type;

}
}

#endif
