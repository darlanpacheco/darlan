
#ifndef BOOST_ASIO_DETAIL_WAIT_OP_HPP
#define BOOST_ASIO_DETAIL_WAIT_OP_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>
#include <boost/asio_detail/operation.hpp>

#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {
namespace detail {

class wait_op
  : public operation
{
public:
  boost::system::error_code ec_;

  void* cancellation_key_;

protected:
  wait_op(func_type func)
    : operation(func),
      cancellation_key_(0)
  {
  }
};

}
}
}

#include <boost/asio_detail/pop_options.hpp>

#endif
