#ifndef BOOST_DESCRIBE_DETAIL_VOID_T_HPP_INCLUDED
#define BOOST_DESCRIBE_DETAIL_VOID_T_HPP_INCLUDED


#include <boost/describe_detail/config.hpp>

#if defined(BOOST_DESCRIBE_CXX11)

namespace boost
{
namespace describe
{
namespace detail
{

template<class...> struct make_void
{
    using type = void;
};

template<class... T> using void_t = typename make_void<T...>::type;

}
}
}

#endif

#endif
