
#ifndef BOOST_ASIO_HANDLER_CONTINUATION_HOOK_HPP
#define BOOST_ASIO_HANDLER_CONTINUATION_HOOK_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>

#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {

inline bool asio_handler_is_continuation(...)
{
  return false;
}

}
}

#include <boost/asio_detail/pop_options.hpp>

#endif
