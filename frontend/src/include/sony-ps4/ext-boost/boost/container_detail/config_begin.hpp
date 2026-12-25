#ifndef BOOST_CONTAINER_CONTAINER_DETAIL_CONFIG_INCLUDED
#define BOOST_CONTAINER_CONTAINER_DETAIL_CONFIG_INCLUDED
#ifndef BOOST_CONFIG_HPP
#include <boost/config.hpp>
#endif

#endif

#ifdef BOOST_MSVC
   #pragma warning (push)
   #pragma warning (disable : 4619)
   #pragma warning (disable : 4127)
   #pragma warning (disable : 4146)
   #pragma warning (disable : 4197)
   #pragma warning (disable : 4251)
   #pragma warning (disable : 4275)
   #pragma warning (disable : 4284)
   #pragma warning (disable : 4290)
   #pragma warning (disable : 4324)
   #pragma warning (disable : 4345)
   #pragma warning (disable : 4355)
   #pragma warning (disable : 4503)
   #pragma warning (disable : 4510)
   #pragma warning (disable : 4511)
   #pragma warning (disable : 4512)
   #pragma warning (disable : 4514)
   #pragma warning (disable : 4521)
   #pragma warning (disable : 4522)
   #pragma warning (disable : 4541)
   #pragma warning (disable : 4584)
   #pragma warning (disable : 4610)
   #pragma warning (disable : 4671)
   #pragma warning (disable : 4673)
   #pragma warning (disable : 4675)
   #pragma warning (disable : 4706)
   #pragma warning (disable : 4710)
   #pragma warning (disable : 4714)
   #pragma warning (disable : 4711)
   #pragma warning (disable : 4786)
   #pragma warning (disable : 4996)
 
#endif


#if defined(BOOST_GCC) && (BOOST_GCC >= 40600)
#pragma GCC diagnostic push
#if BOOST_GCC < 90300
#pragma GCC diagnostic ignored "-Wsign-conversion"
#endif
#endif
