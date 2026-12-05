#pragma once

#include <cstdint>
#include <stdexcept>

// @hl-instantiate cpp_clamp<int64_t>
// @hl-instantiate cpp_clamp<double>
template <typename T>
T cpp_clamp(T val, T lo, T hi) {
  if (val < lo) return lo;
  if (val > hi) return hi;
  return val;
}

class Counter {
public:
  Counter(int64_t initial) : value_(initial) {}

  int64_t add(int64_t delta) {
    if (delta < 0) {
      throw std::runtime_error("negative delta not allowed");
    }
    value_ += delta;
    return value_;
  }

  int64_t value() const {
    return value_;
  }

  void reset() {
    value_ = 0;
  }

private:
  int64_t value_;
};
