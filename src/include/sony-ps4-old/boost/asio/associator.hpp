
#ifndef BOOST_ASIO_ASSOCIATOR_HPP
#define BOOST_ASIO_ASSOCIATOR_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio/detail/config.hpp>

#include <boost/asio/detail/push_options.hpp>

namespace boost {
namespace asio {

template <template <typename, typename> class Associator,
    typename T, typename DefaultCandidate>
struct associator
{
};

}
}

#include <boost/asio/detail/pop_options.hpp>

#endif
