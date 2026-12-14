
#ifndef BOOST_ASIO_DETAIL_FUNCTIONAL_HPP
#define BOOST_ASIO_DETAIL_FUNCTIONAL_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio/detail/config.hpp>
#include <functional>

namespace boost {
namespace asio {
namespace detail {

using std::function;

}

using std::ref;
using std::reference_wrapper;

}
}

#endif
