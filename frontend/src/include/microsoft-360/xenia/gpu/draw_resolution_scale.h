#ifndef XENIA_GPU_DRAW_RESOLUTION_SCALE_H_
#define XENIA_GPU_DRAW_RESOLUTION_SCALE_H_

#include <algorithm>
#include <cstdint>
#include <numeric>

namespace xe {
namespace gpu {

struct DrawResolutionScale {
  static constexpr uint32_t kGuestHeight = 720;
  static constexpr uint32_t kMaxLayoutScale = 7;

  uint32_t host = 1;
  uint32_t guest = 1;

  static DrawResolutionScale ForHeight(uint32_t height) {
    height = std::clamp(height, uint32_t(1), kGuestHeight * kMaxLayoutScale);
    const uint32_t divisor = std::gcd(height, kGuestHeight);
    return DrawResolutionScale{height / divisor, kGuestHeight / divisor};
  }

  bool IsScaled() const { return host != guest; }
  float Ratio() const { return float(host) / float(guest); }
  double Area() const {
    return double(host) * host / (double(guest) * guest);
  }
  uint32_t Layout() const { return (host + guest - 1) / guest; }
  uint32_t HalfPixel() const { return (host + guest - 1) / (2 * guest); }

  uint32_t ToHost(uint32_t guest_pixel) const {
    return uint32_t((uint64_t(2) * host * guest_pixel + (guest - 1)) /
                    (2 * guest));
  }
  int32_t ToHostSigned(int32_t guest_pixel) const {
    const int32_t periods =
        guest_pixel < 0
            ? int32_t((-int64_t(guest_pixel) + guest - 1) / guest)
            : 0;
    return int32_t(ToHost(uint32_t(guest_pixel + periods * int32_t(guest)))) -
           periods * int32_t(host);
  }
  int32_t OffsetToHost(int32_t guest_offset) const {
    return guest_offset < 0 ? -int32_t(ToHost(uint32_t(-guest_offset)))
                            : int32_t(ToHost(uint32_t(guest_offset)));
  }
  uint32_t ToGuest(uint32_t host_pixel) const {
    return uint32_t((uint64_t(2) * guest * host_pixel + guest) / (2 * host));
  }
  uint32_t TextureSize(uint32_t guest_size) const {
    return std::max(ToHost(guest_size), uint32_t(1));
  }
  uint32_t RenderTargetSize(uint32_t guest_size) const {
    const uint32_t nearest =
        uint32_t((uint64_t(2) * host * guest_size - host) / (2 * guest));
    return std::max(ToHost(guest_size), nearest + 1);
  }
};

inline DrawResolutionScale draw_resolution_scale;

}
}

#endif
