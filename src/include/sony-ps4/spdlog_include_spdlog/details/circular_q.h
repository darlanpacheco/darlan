
#pragma once

#include <cassert>
#include <vector>

#include <spdlog_include_spdlog/common.h>

namespace spdlog {
namespace details {
template <typename T>
class circular_q {
    size_t max_items_ = 0;
    typename std::vector<T>::size_type head_ = 0;
    typename std::vector<T>::size_type tail_ = 0;
    size_t overrun_counter_ = 0;
    std::vector<T> v_;

public:
    using value_type = T;

    circular_q() = default;

    explicit circular_q(size_t max_items)
        : max_items_(max_items + 1)
          ,
          v_(max_items_) {}

    circular_q(const circular_q &) = default;
    circular_q &operator=(const circular_q &) = default;

    circular_q(circular_q &&other) noexcept { copy_moveable(std::move(other)); }

    circular_q &operator=(circular_q &&other) noexcept {
        copy_moveable(std::move(other));
        return *this;
    }

    void push_back(T &&item) {
        if (max_items_ > 0) {
            v_[tail_] = std::move(item);
            tail_ = (tail_ + 1) % max_items_;

            if (tail_ == head_)
            {
                head_ = (head_ + 1) % max_items_;
                ++overrun_counter_;
            }
        }
    }

    [[nodiscard]] const T &front() const { return v_[head_]; }

    [[nodiscard]] T &front() { return v_[head_]; }

    [[nodiscard]] size_t size() const {
        if (tail_ >= head_) {
            return tail_ - head_;
        } else {
            return max_items_ - (head_ - tail_);
        }
    }

    const T &operator[](size_t idx) const {
        assert(idx < size());
        assert(max_items_ > 0);
        return v_[(head_ + idx) % max_items_];
    }

    void pop_front() {
        if (!empty()) {
            head_ = (head_ + 1) % max_items_;
        }
    }

    [[nodiscard]] bool empty() const { return tail_ == head_; }

    [[nodiscard]] bool full() const {
        if (max_items_ > 0) {
            return ((tail_ + 1) % max_items_) == head_;
        }
        return true;
    }

    [[nodiscard]] size_t overrun_counter() const { return overrun_counter_; }

    void reset_overrun_counter() { overrun_counter_ = 0; }

private:
    void copy_moveable(circular_q &&other) noexcept {
        max_items_ = other.max_items_;
        head_ = other.head_;
        tail_ = other.tail_;
        overrun_counter_ = other.overrun_counter_;
        v_ = std::move(other.v_);

        other.max_items_ = 0;
        other.head_ = other.tail_ = 0;
        other.overrun_counter_ = 0;
    }
};
}
}
