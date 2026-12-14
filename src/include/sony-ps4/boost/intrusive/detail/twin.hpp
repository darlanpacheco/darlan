
#ifndef BOOST_INTRUSIVE_DETAIL_TWIN_HPP
#define BOOST_INTRUSIVE_DETAIL_TWIN_HPP

#ifndef BOOST_CONFIG_HPP
#  include <boost/config.hpp>
#endif

#if defined(BOOST_HAS_PRAGMA_ONCE)
#  pragma once
#endif


namespace boost {
namespace intrusive {

template <class T>
struct twin
{
   typedef T type;
   twin()
      : first(), second()
   {}

   twin(const type &f, const type &s)
      : first(f), second(s)
   {}

   T first;
   T second;
};

}
}

#endif
