
#ifndef BOOST_ASIO_ERROR_HPP
#define BOOST_ASIO_ERROR_HPP

#if defined(_MSC_VER) && (_MSC_VER >= 1200)
# pragma once
#endif

#include <boost/asio_detail/config.hpp>
#include <boost/cerrno.hpp>
#include <boost/system/error_code.hpp>
#include <boost/system/system_error.hpp>
#if defined(BOOST_ASIO_WINDOWS) \
  || defined(__CYGWIN__) \
  || defined(BOOST_ASIO_WINDOWS_RUNTIME)
# include <winerror.h>
#else
# include <cerrno>
# include <netdb.h>
#endif

#if defined(GENERATING_DOCUMENTATION)
# define BOOST_ASIO_NATIVE_ERROR(e) implementation_defined
# define BOOST_ASIO_SOCKET_ERROR(e) implementation_defined
# define BOOST_ASIO_NETDB_ERROR(e) implementation_defined
# define BOOST_ASIO_GETADDRINFO_ERROR(e) implementation_defined
# define BOOST_ASIO_WIN_OR_POSIX(e_win, e_posix) implementation_defined
#elif defined(BOOST_ASIO_WINDOWS_RUNTIME)
# define BOOST_ASIO_NATIVE_ERROR(e) __HRESULT_FROM_WIN32(e)
# define BOOST_ASIO_SOCKET_ERROR(e) __HRESULT_FROM_WIN32(WSA ## e)
# define BOOST_ASIO_NETDB_ERROR(e) __HRESULT_FROM_WIN32(WSA ## e)
# define BOOST_ASIO_GETADDRINFO_ERROR(e) __HRESULT_FROM_WIN32(WSA ## e)
# define BOOST_ASIO_WIN_OR_POSIX(e_win, e_posix) e_win
#elif defined(BOOST_ASIO_WINDOWS) || defined(__CYGWIN__)
# define BOOST_ASIO_NATIVE_ERROR(e) e
# define BOOST_ASIO_SOCKET_ERROR(e) WSA ## e
# define BOOST_ASIO_NETDB_ERROR(e) WSA ## e
# define BOOST_ASIO_GETADDRINFO_ERROR(e) WSA ## e
# define BOOST_ASIO_WIN_OR_POSIX(e_win, e_posix) e_win
#else
# define BOOST_ASIO_NATIVE_ERROR(e) e
# define BOOST_ASIO_SOCKET_ERROR(e) e
# define BOOST_ASIO_NETDB_ERROR(e) e
# define BOOST_ASIO_GETADDRINFO_ERROR(e) e
# define BOOST_ASIO_WIN_OR_POSIX(e_win, e_posix) e_posix
#endif

#include <boost/asio_detail/push_options.hpp>

namespace boost {
namespace asio {
namespace error {

enum basic_errors
{
  access_denied = BOOST_ASIO_SOCKET_ERROR(EACCES),

  address_family_not_supported = BOOST_ASIO_SOCKET_ERROR(EAFNOSUPPORT),

  address_in_use = BOOST_ASIO_SOCKET_ERROR(EADDRINUSE),

  already_connected = BOOST_ASIO_SOCKET_ERROR(EISCONN),

  already_started = BOOST_ASIO_SOCKET_ERROR(EALREADY),

  broken_pipe = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(ERROR_BROKEN_PIPE),
      BOOST_ASIO_NATIVE_ERROR(EPIPE)),

  connection_aborted = BOOST_ASIO_SOCKET_ERROR(ECONNABORTED),

  connection_refused = BOOST_ASIO_SOCKET_ERROR(ECONNREFUSED),

  connection_reset = BOOST_ASIO_SOCKET_ERROR(ECONNRESET),

  bad_descriptor = BOOST_ASIO_SOCKET_ERROR(EBADF),

  fault = BOOST_ASIO_SOCKET_ERROR(EFAULT),

  host_unreachable = BOOST_ASIO_SOCKET_ERROR(EHOSTUNREACH),

  in_progress = BOOST_ASIO_SOCKET_ERROR(EINPROGRESS),

  interrupted = BOOST_ASIO_SOCKET_ERROR(EINTR),

  invalid_argument = BOOST_ASIO_SOCKET_ERROR(EINVAL),

  message_size = BOOST_ASIO_SOCKET_ERROR(EMSGSIZE),

  name_too_long = BOOST_ASIO_SOCKET_ERROR(ENAMETOOLONG),

  network_down = BOOST_ASIO_SOCKET_ERROR(ENETDOWN),

  network_reset = BOOST_ASIO_SOCKET_ERROR(ENETRESET),

  network_unreachable = BOOST_ASIO_SOCKET_ERROR(ENETUNREACH),

  no_descriptors = BOOST_ASIO_SOCKET_ERROR(EMFILE),

  no_buffer_space = BOOST_ASIO_SOCKET_ERROR(ENOBUFS),

  no_memory = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(ERROR_OUTOFMEMORY),
      BOOST_ASIO_NATIVE_ERROR(ENOMEM)),

  no_permission = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(ERROR_ACCESS_DENIED),
      BOOST_ASIO_NATIVE_ERROR(EPERM)),

  no_protocol_option = BOOST_ASIO_SOCKET_ERROR(ENOPROTOOPT),

  no_such_device = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(ERROR_BAD_UNIT),
      BOOST_ASIO_NATIVE_ERROR(ENODEV)),

  not_connected = BOOST_ASIO_SOCKET_ERROR(ENOTCONN),

  not_socket = BOOST_ASIO_SOCKET_ERROR(ENOTSOCK),

  operation_aborted = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(ERROR_OPERATION_ABORTED),
      BOOST_ASIO_NATIVE_ERROR(ECANCELED)),

  operation_not_supported = BOOST_ASIO_SOCKET_ERROR(EOPNOTSUPP),

  shut_down = BOOST_ASIO_SOCKET_ERROR(ESHUTDOWN),

  timed_out = BOOST_ASIO_SOCKET_ERROR(ETIMEDOUT),

  try_again = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(ERROR_RETRY),
      BOOST_ASIO_NATIVE_ERROR(EAGAIN)),

  would_block = BOOST_ASIO_SOCKET_ERROR(EWOULDBLOCK)
};

enum netdb_errors
{
  host_not_found = BOOST_ASIO_NETDB_ERROR(HOST_NOT_FOUND),

  host_not_found_try_again = BOOST_ASIO_NETDB_ERROR(TRY_AGAIN),

  no_data = BOOST_ASIO_NETDB_ERROR(NO_DATA),

  no_recovery = BOOST_ASIO_NETDB_ERROR(NO_RECOVERY)
};

enum addrinfo_errors
{
  service_not_found = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(WSATYPE_NOT_FOUND),
      BOOST_ASIO_GETADDRINFO_ERROR(EAI_SERVICE)),

  socket_type_not_supported = BOOST_ASIO_WIN_OR_POSIX(
      BOOST_ASIO_NATIVE_ERROR(WSAESOCKTNOSUPPORT),
      BOOST_ASIO_GETADDRINFO_ERROR(EAI_SOCKTYPE))
};

enum misc_errors
{
  already_open = 1,

  eof,

  not_found,

  fd_set_failure
};

#if !defined(BOOST_ASIO_ERROR_LOCATION) \
  && !defined(BOOST_ASIO_DISABLE_ERROR_LOCATION) \
  && defined(BOOST_ASIO_HAS_BOOST_CONFIG) \
  && (BOOST_VERSION >= 107900)

# define BOOST_ASIO_ERROR_LOCATION(e) \
  do { \
    BOOST_STATIC_CONSTEXPR boost::source_location loc \
      = BOOST_CURRENT_LOCATION; \
    (e).assign((e), &loc); \
  } while (false)

#else

# define BOOST_ASIO_ERROR_LOCATION(e) (void)0

#endif

inline void clear(boost::system::error_code& ec)
{
  ec = boost::system::error_code();
}

inline const boost::system::error_category& get_system_category()
{
  return boost::system::system_category();
}

#if !defined(BOOST_ASIO_WINDOWS) && !defined(__CYGWIN__)

extern BOOST_ASIO_DECL
const boost::system::error_category& get_netdb_category();

extern BOOST_ASIO_DECL
const boost::system::error_category& get_addrinfo_category();

#else

inline const boost::system::error_category& get_netdb_category()
{
  return get_system_category();
}

inline const boost::system::error_category& get_addrinfo_category()
{
  return get_system_category();
}

#endif

extern BOOST_ASIO_DECL
const boost::system::error_category& get_misc_category();

static const boost::system::error_category&
  system_category BOOST_ASIO_UNUSED_VARIABLE
  = boost::asio::error::get_system_category();
static const boost::system::error_category&
  netdb_category BOOST_ASIO_UNUSED_VARIABLE
  = boost::asio::error::get_netdb_category();
static const boost::system::error_category&
  addrinfo_category BOOST_ASIO_UNUSED_VARIABLE
  = boost::asio::error::get_addrinfo_category();
static const boost::system::error_category&
  misc_category BOOST_ASIO_UNUSED_VARIABLE
  = boost::asio::error::get_misc_category();

}
}
}

namespace boost {
namespace system {

template<> struct is_error_code_enum<boost::asio::error::basic_errors>
{
  static const bool value = true;
};

template<> struct is_error_code_enum<boost::asio::error::netdb_errors>
{
  static const bool value = true;
};

template<> struct is_error_code_enum<boost::asio::error::addrinfo_errors>
{
  static const bool value = true;
};

template<> struct is_error_code_enum<boost::asio::error::misc_errors>
{
  static const bool value = true;
};

}
}

namespace boost {
namespace asio {
namespace error {

inline boost::system::error_code make_error_code(basic_errors e)
{
  return boost::system::error_code(
      static_cast<int>(e), get_system_category());
}

inline boost::system::error_code make_error_code(netdb_errors e)
{
  return boost::system::error_code(
      static_cast<int>(e), get_netdb_category());
}

inline boost::system::error_code make_error_code(addrinfo_errors e)
{
  return boost::system::error_code(
      static_cast<int>(e), get_addrinfo_category());
}

inline boost::system::error_code make_error_code(misc_errors e)
{
  return boost::system::error_code(
      static_cast<int>(e), get_misc_category());
}

}
namespace stream_errc {
  using error::eof;
  using error::not_found;
}
namespace socket_errc {
  using error::already_open;
  using error::not_found;
}
namespace resolver_errc {
  using error::host_not_found;
  const error::netdb_errors try_again = error::host_not_found_try_again;
  using error::service_not_found;
}
}
}

#include <boost/asio_detail/pop_options.hpp>

#undef BOOST_ASIO_NATIVE_ERROR
#undef BOOST_ASIO_SOCKET_ERROR
#undef BOOST_ASIO_NETDB_ERROR
#undef BOOST_ASIO_GETADDRINFO_ERROR
#undef BOOST_ASIO_WIN_OR_POSIX

#if defined(BOOST_ASIO_HEADER_ONLY)
# include <boost/asio_impl/error.ipp>
#endif

#endif
