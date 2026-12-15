#ifndef BOOST_TYPE_TRAITS_IS_NONCOPYABLE_HPP_INCLUDED
#define BOOST_TYPE_TRAITS_IS_NONCOPYABLE_HPP_INCLUDED


#include <boost/type_traits/is_base_and_derived.hpp>

namespace boost
{

#ifndef BOOST_NONCOPYABLE_BASE_TOKEN_DEFINED
#define BOOST_NONCOPYABLE_BASE_TOKEN_DEFINED


namespace noncopyable_
{
    struct base_token {};
}

#endif

template<class T> struct is_noncopyable: is_base_and_derived<noncopyable_::base_token, T>
{
};

}

#endif
