
#ifndef BOOST_ASIO_EXECUTION_BAD_EXECUTOR_HPP
#define BOOST_ASIO_EXECUTION_BAD_EXECUTOR_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>
#include <exception>
#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {
namespace execution {

class bad_executor
  : public std::exception
{
public:
  BOOST_ASIO_DECL bad_executor() noexcept;

  BOOST_ASIO_DECL virtual const char* what() const noexcept;
};

}
}
}

#include <boost/asio_detail/pop_options.hpp>

#if defined(BOOST_ASIO_HEADER_ONLY)
# include <boost/asio_execution_impl/bad_executor.ipp>
#endif

#endif
