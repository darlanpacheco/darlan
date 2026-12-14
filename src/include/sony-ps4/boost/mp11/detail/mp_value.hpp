#ifndef BOOST_MP11_DETAIL_MP_VALUE_HPP_INCLUDED
#define BOOST_MP11_DETAIL_MP_VALUE_HPP_INCLUDED


#include <boost/mp11/detail/config.hpp>
#include <type_traits>

#if defined(BOOST_MP11_HAS_TEMPLATE_AUTO)

namespace boost
{
namespace mp11
{

template<auto A> using mp_value = std::integral_constant<decltype(A), A>;

}
}

#endif

#endif
