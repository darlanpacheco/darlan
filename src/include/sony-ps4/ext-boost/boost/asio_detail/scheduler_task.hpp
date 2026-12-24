
#ifndef BOOST_ASIO_DETAIL_SCHEDULER_TASK_HPP
#define BOOST_ASIO_DETAIL_SCHEDULER_TASK_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/op_queue.hpp>

#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {
namespace detail {

class scheduler_operation;

class scheduler_task
{
public:
  virtual void run(long usec, op_queue<scheduler_operation>& ops) = 0;

  virtual void interrupt() = 0;

protected:
  ~scheduler_task()
  {
  }
};

}
}
}

#include <boost/asio_detail/pop_options.hpp>

#endif
