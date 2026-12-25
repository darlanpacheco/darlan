#ifndef BOOST_SYSTEM_DETAIL_THROWS_HPP_INCLUDED
#define BOOST_SYSTEM_DETAIL_THROWS_HPP_INCLUDED


namespace boost
{

namespace system
{

class error_code;

}


namespace detail
{


inline system::error_code* throws()
{

    return reinterpret_cast<system::error_code*>(8);
}

}

inline system::error_code& throws()
{
    return *detail::throws();
}

}

#endif
