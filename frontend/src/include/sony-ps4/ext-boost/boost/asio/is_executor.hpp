
#ifndef BOOST_ASIO_IS_EXECUTOR_HPP
#define BOOST_ASIO_IS_EXECUTOR_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>
#include <boost/asio_detail/is_executor.hpp>

#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {

template <typename T>
struct is_executor
#if defined(GENERATING_DOCUMENTATION)
  : integral_constant<bool, automatically_determined>
#else
  : boost::asio::detail::is_executor<T>
#endif
{
};

}
}

#include <boost/asio_detail/pop_options.hpp>

#endif
