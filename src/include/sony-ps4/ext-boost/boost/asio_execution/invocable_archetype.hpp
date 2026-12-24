
#ifndef BOOST_ASIO_EXECUTION_INVOCABLE_ARCHETYPE_HPP
#define BOOST_ASIO_EXECUTION_INVOCABLE_ARCHETYPE_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>
#include <boost/asio_detail/type_traits.hpp>

#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {
namespace execution {

struct invocable_archetype
{
  template <typename... Args>
  void operator()(Args&&...)
  {
  }
};

}
}
}

#include <boost/asio_detail/pop_options.hpp>

#endif

