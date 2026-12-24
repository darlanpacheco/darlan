#ifndef BOOST_SYSTEM_DETAIL_STD_CATEGORY_HPP_INCLUDED
#define BOOST_SYSTEM_DETAIL_STD_CATEGORY_HPP_INCLUDED


#include <boost/system_detail/error_category.hpp>
#include <boost/config.hpp>
#include <system_error>


namespace boost
{

namespace system
{

namespace detail
{

template<unsigned Id> struct id_wrapper {};

class BOOST_SYMBOL_VISIBLE std_category: public std::error_category
{
private:

    boost::system::error_category const * pc_;

public:

    boost::system::error_category const & original_category() const BOOST_NOEXCEPT
    {
        return *pc_;
    }

public:

    template<unsigned Id>
    explicit std_category( boost::system::error_category const * pc, id_wrapper<Id> ): pc_( pc )
    {
#if defined(_MSC_VER) && defined(_CPPLIB_VER) && _MSC_VER >= 1900 && _MSC_VER < 2000


#if !defined(BOOST_NO_CXX11_STATIC_ASSERT)

        static_assert( Id == 0, "This constructor should only be called with Id == 0 under MS STL 14.0+" );

#endif

#endif
    }

    const char * name() const BOOST_NOEXCEPT BOOST_OVERRIDE
    {
        return pc_->name();
    }

    std::string message( int ev ) const BOOST_OVERRIDE
    {
        return pc_->message( ev );
    }

    std::error_condition default_error_condition( int ev ) const BOOST_NOEXCEPT BOOST_OVERRIDE
    {
        return pc_->default_error_condition( ev );
    }

    inline bool equivalent( int code, const std::error_condition & condition ) const BOOST_NOEXCEPT BOOST_OVERRIDE;
    inline bool equivalent( const std::error_code & code, int condition ) const BOOST_NOEXCEPT BOOST_OVERRIDE;
};

}

}

}

#endif
