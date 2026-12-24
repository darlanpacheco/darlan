
#ifndef BOOST_POOLFWD_HPP
#define BOOST_POOLFWD_HPP



#include <boost/config.hpp>

#include <cstddef>

#include <boost/pool_detail/mutex.hpp>

namespace boost {

template <typename SizeType = std::size_t>
class simple_segregated_storage;

struct default_user_allocator_new_delete;
struct default_user_allocator_malloc_free;

template <typename UserAllocator = default_user_allocator_new_delete>
class pool;

template <typename T, typename UserAllocator = default_user_allocator_new_delete>
class object_pool;

template <typename Tag, unsigned RequestedSize,
    typename UserAllocator = default_user_allocator_new_delete,
    typename Mutex = details::pool::default_mutex,
    unsigned NextSize = 32,
    unsigned MaxSize = 0>
class singleton_pool;

struct pool_allocator_tag;

template <typename T,
    typename UserAllocator = default_user_allocator_new_delete,
    typename Mutex = details::pool::default_mutex,
    unsigned NextSize = 32,
    unsigned MaxSize = 0>
class pool_allocator;

struct fast_pool_allocator_tag;

template <typename T,
    typename UserAllocator = default_user_allocator_new_delete,
    typename Mutex = details::pool::default_mutex,
    unsigned NextSize = 32,
    unsigned MaxSize = 0>
class fast_pool_allocator;

}

#endif
