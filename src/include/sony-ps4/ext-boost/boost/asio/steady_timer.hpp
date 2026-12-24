
#ifndef BOOST_ASIO_STEADY_TIMER_HPP
#define BOOST_ASIO_STEADY_TIMER_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>
#include <boost/asio/basic_waitable_timer.hpp>
#include <boost/asio_detail/chrono.hpp>

namespace boost {
namespace asio {

typedef basic_waitable_timer<chrono::steady_clock> steady_timer;

}
}

#endif
