
#ifndef BOOST_ASIO_ASSOCIATED_CANCELLATION_SLOT_HPP
#define BOOST_ASIO_ASSOCIATED_CANCELLATION_SLOT_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio/detail/config.hpp>
#include <boost/asio/associator.hpp>
#include <boost/asio/cancellation_signal.hpp>
#include <boost/asio/detail/functional.hpp>
#include <boost/asio/detail/type_traits.hpp>

#include <boost/asio/detail/push_options.hpp>

namespace boost {
namespace asio {

template <typename T, typename CancellationSlot>
struct associated_cancellation_slot;

namespace detail {

template <typename T, typename = void>
struct has_cancellation_slot_type : false_type
{
};

template <typename T>
struct has_cancellation_slot_type<T, void_t<typename T::cancellation_slot_type>>
  : true_type
{
};

template <typename T, typename S, typename = void, typename = void>
struct associated_cancellation_slot_impl
{
  typedef void asio_associated_cancellation_slot_is_unspecialised;

  typedef S type;

  static type get(const T&) noexcept
  {
    return type();
  }

  static const type& get(const T&, const S& s) noexcept
  {
    return s;
  }
};

template <typename T, typename S>
struct associated_cancellation_slot_impl<T, S,
  void_t<typename T::cancellation_slot_type>>
{
  typedef typename T::cancellation_slot_type type;

  static auto get(const T& t) noexcept
    -> decltype(t.get_cancellation_slot())
  {
    return t.get_cancellation_slot();
  }

  static auto get(const T& t, const S&) noexcept
    -> decltype(t.get_cancellation_slot())
  {
    return t.get_cancellation_slot();
  }
};

template <typename T, typename S>
struct associated_cancellation_slot_impl<T, S,
  enable_if_t<
    !has_cancellation_slot_type<T>::value
  >,
  void_t<
    typename associator<associated_cancellation_slot, T, S>::type
  >> : associator<associated_cancellation_slot, T, S>
{
};

}

template <typename T, typename CancellationSlot = cancellation_slot>
struct associated_cancellation_slot
#if !defined(GENERATING_DOCUMENTATION)
  : detail::associated_cancellation_slot_impl<T, CancellationSlot>
#endif
{
#if defined(GENERATING_DOCUMENTATION)
  typedef see_below type;

  static decltype(auto) get(const T& t) noexcept;

  static decltype(auto) get(const T& t,
      const CancellationSlot& s) noexcept;
#endif
};

template <typename T>
BOOST_ASIO_NODISCARD inline typename associated_cancellation_slot<T>::type
get_associated_cancellation_slot(const T& t) noexcept
{
  return associated_cancellation_slot<T>::get(t);
}

template <typename T, typename CancellationSlot>
BOOST_ASIO_NODISCARD inline auto get_associated_cancellation_slot(
    const T& t, const CancellationSlot& st) noexcept
  -> decltype(associated_cancellation_slot<T, CancellationSlot>::get(t, st))
{
  return associated_cancellation_slot<T, CancellationSlot>::get(t, st);
}

template <typename T, typename CancellationSlot = cancellation_slot>
using associated_cancellation_slot_t =
  typename associated_cancellation_slot<T, CancellationSlot>::type;

namespace detail {

template <typename T, typename S, typename = void>
struct associated_cancellation_slot_forwarding_base
{
};

template <typename T, typename S>
struct associated_cancellation_slot_forwarding_base<T, S,
    enable_if_t<
      is_same<
        typename associated_cancellation_slot<T,
          S>::asio_associated_cancellation_slot_is_unspecialised,
        void
      >::value
    >>
{
  typedef void asio_associated_cancellation_slot_is_unspecialised;
};

}

template <typename T, typename CancellationSlot>
struct associated_cancellation_slot<reference_wrapper<T>, CancellationSlot>
#if !defined(GENERATING_DOCUMENTATION)
  : detail::associated_cancellation_slot_forwarding_base<T, CancellationSlot>
#endif
{
  typedef typename associated_cancellation_slot<T, CancellationSlot>::type type;

  static type get(reference_wrapper<T> t) noexcept
  {
    return associated_cancellation_slot<T, CancellationSlot>::get(t.get());
  }

  static auto get(reference_wrapper<T> t, const CancellationSlot& s) noexcept
    -> decltype(
      associated_cancellation_slot<T, CancellationSlot>::get(t.get(), s))
  {
    return associated_cancellation_slot<T, CancellationSlot>::get(t.get(), s);
  }
};

}
}

#include <boost/asio/detail/pop_options.hpp>

#endif
