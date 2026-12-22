

#pragma once

#include <iterator>
#include <type_traits>

namespace Common {

template <typename T>
concept IsContiguousContainer = std::contiguous_iterator<typename T::iterator>;

}
