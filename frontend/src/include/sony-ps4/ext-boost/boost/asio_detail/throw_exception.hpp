
#ifndef BOOST_ASIO_DETAIL_THROW_EXCEPTION_HPP
#define BOOST_ASIO_DETAIL_THROW_EXCEPTION_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>

#if defined(BOOST_ASIO_HAS_BOOST_THROW_EXCEPTION)
# include <boost/throw_exception.hpp>
#endif

namespace boost {
namespace asio {
namespace detail {

#if defined(BOOST_ASIO_HAS_BOOST_THROW_EXCEPTION)
using boost::throw_exception;
#else

template <typename Exception>
void throw_exception(
    const Exception& e
    BOOST_ASIO_SOURCE_LOCATION_DEFAULTED_PARAM);

# if !defined(BOOST_ASIO_NO_EXCEPTIONS)
template <typename Exception>
void throw_exception(
    const Exception& e
    BOOST_ASIO_SOURCE_LOCATION_PARAM)
{
  throw e;
}
# endif

#endif

}
}
}

#endif
