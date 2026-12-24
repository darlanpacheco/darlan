
#ifndef BOOST_ASIO_EXECUTION_CONTEXT_HPP
#define BOOST_ASIO_EXECUTION_CONTEXT_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>
#include <cstddef>
#include <stdexcept>
#include <typeinfo>
#include <boost/asio_detail/noncopyable.hpp>

#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {

class execution_context;
class io_context;

#if !defined(GENERATING_DOCUMENTATION)
template <typename Service> Service& use_service(execution_context&);
template <typename Service> Service& use_service(io_context&);
template <typename Service> void add_service(execution_context&, Service*);
template <typename Service> bool has_service(execution_context&);
#endif

namespace detail { class service_registry; }

class execution_context
  : private noncopyable
{
public:
  class id;
  class service;

public:
  BOOST_ASIO_DECL execution_context();

  BOOST_ASIO_DECL ~execution_context();

protected:
  BOOST_ASIO_DECL void shutdown();

  BOOST_ASIO_DECL void destroy();

public:
  enum fork_event
  {
    fork_prepare,

    fork_parent,

    fork_child
  };

  BOOST_ASIO_DECL void notify_fork(fork_event event);

  template <typename Service>
  friend Service& use_service(execution_context& e);

  template <typename Service>
  friend Service& use_service(io_context& ioc);

  template <typename Service, typename... Args>
  friend Service& make_service(execution_context& e, Args&&... args);

  template <typename Service>
  friend void add_service(execution_context& e, Service* svc);

  template <typename Service>
  friend bool has_service(execution_context& e);

private:
  boost::asio::detail::service_registry* service_registry_;
};

class execution_context::id
  : private noncopyable
{
public:
  id() {}
};

class execution_context::service
  : private noncopyable
{
public:
  execution_context& context();

protected:
  BOOST_ASIO_DECL service(execution_context& owner);

  BOOST_ASIO_DECL virtual ~service();

private:
  virtual void shutdown() = 0;

  BOOST_ASIO_DECL virtual void notify_fork(
      execution_context::fork_event event);

  friend class boost::asio::detail::service_registry;
  struct key
  {
    key() : type_info_(0), id_(0) {}
    const std::type_info* type_info_;
    const execution_context::id* id_;
  } key_;

  execution_context& owner_;
  service* next_;
};

class service_already_exists
  : public std::logic_error
{
public:
  BOOST_ASIO_DECL service_already_exists();
};

class invalid_service_owner
  : public std::logic_error
{
public:
  BOOST_ASIO_DECL invalid_service_owner();
};

namespace detail {

template <typename Type>
class service_id
  : public execution_context::id
{
};

template <typename Type>
class execution_context_service_base
  : public execution_context::service
{
public:
  static service_id<Type> id;

  execution_context_service_base(execution_context& e)
    : execution_context::service(e)
  {
  }
};

template <typename Type>
service_id<Type> execution_context_service_base<Type>::id;

}
}
}

#include <boost/asio_detail/pop_options.hpp>

#include <boost/asio_impl/execution_context.hpp>
#if defined(BOOST_ASIO_HEADER_ONLY)
# include <boost/asio_impl/execution_context.ipp>
#endif

#endif
