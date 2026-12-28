#ifndef XENIA_GPU_DRAW_RESOLUTION_SCALE_SPIRV_H_
#define XENIA_GPU_DRAW_RESOLUTION_SCALE_SPIRV_H_

#include "xenia/gpu/draw_resolution_scale.h"
#include "xenia/gpu/spirv_builder.h"
#include "xenia/gpu/spirv_compatibility.h"

namespace xe {
namespace gpu {

class DrawResolutionScaleSpirv {
 public:
  DrawResolutionScaleSpirv(SpirvBuilder& builder, DrawResolutionScale scale)
      : builder_(builder), scale_(scale), type_uint_(builder.makeUintType(32)) {}

  spv::Id ToHost(spv::Id guest_pixel) {
    if (scale_.guest == 1) {
      return Multiply(guest_pixel, scale_.host);
    }
    return Divide(AddConstant(Multiply(guest_pixel, 2 * scale_.host),
                              scale_.guest - 1),
                  2 * scale_.guest);
  }

  spv::Id ToGuest(spv::Id host_pixel) {
    if (scale_.guest == 1) {
      return Divide(host_pixel, scale_.host);
    }
    return Divide(
        AddConstant(Multiply(host_pixel, 2 * scale_.guest), scale_.guest),
        2 * scale_.host);
  }

  spv::Id HostToLayout(spv::Id host_pixel) {
    if (scale_.guest == 1) {
      return host_pixel;
    }
    const spv::Id guest_pixel = ToGuest(host_pixel);
    return Add(Multiply(guest_pixel, scale_.Layout()),
               Subtract(host_pixel, ToHost(guest_pixel)));
  }

  spv::Id LayoutToHost(spv::Id layout_pixel) {
    if (scale_.guest == 1) {
      return layout_pixel;
    }
    const spv::Id guest_pixel = Divide(layout_pixel, scale_.Layout());
    const spv::Id first = ToHost(guest_pixel);
    const spv::Id end = ToHost(AddConstant(guest_pixel, 1));
    const spv::Id position =
        Add(first, Subtract(layout_pixel,
                            Multiply(guest_pixel, scale_.Layout())));
    const spv::Id last = Subtract(end, builder_.makeUintConstant(1));
    const spv::Id inside = Select(
        builder_.createBinOp(spv::OpULessThan, builder_.makeBoolType(),
                             position, end),
        position, last);
    if (scale_.host >= scale_.guest) {
      return inside;
    }
    const spv::Id nearest = Divide(
        AddConstant(Multiply(guest_pixel, 2 * scale_.host), scale_.host),
        2 * scale_.guest);
    const spv::Id block_last = Subtract(
        ToHost(AddConstant(
            builder_.createBinOp(spv::OpBitwiseOr, type_uint_, guest_pixel,
                                 builder_.makeUintConstant(7)),
            1)),
        builder_.makeUintConstant(1));
    const spv::Id nearest_in_block = Select(
        builder_.createBinOp(spv::OpULessThan, builder_.makeBoolType(),
                             nearest, block_last),
        nearest, block_last);
    return Select(builder_.createBinOp(spv::OpIEqual, builder_.makeBoolType(),
                                       first, end),
                  nearest_in_block, inside);
  }

  spv::Id Add(spv::Id a, spv::Id b) {
    return builder_.createBinOp(spv::OpIAdd, type_uint_, a, b);
  }
  spv::Id AddConstant(spv::Id a, uint32_t b) {
    return b ? Add(a, builder_.makeUintConstant(b)) : a;
  }
  spv::Id Subtract(spv::Id a, spv::Id b) {
    return builder_.createBinOp(spv::OpISub, type_uint_, a, b);
  }
  spv::Id Multiply(spv::Id a, uint32_t b) {
    return b == 1 ? a
                  : builder_.createBinOp(spv::OpIMul, type_uint_, a,
                                         builder_.makeUintConstant(b));
  }
  spv::Id Divide(spv::Id a, uint32_t b) {
    return b == 1 ? a
                  : builder_.createBinOp(spv::OpUDiv, type_uint_, a,
                                         builder_.makeUintConstant(b));
  }
  spv::Id Select(spv::Id condition, spv::Id a, spv::Id b) {
    return builder_.createTriOp(spv::OpSelect, type_uint_, condition, a, b);
  }

 private:
  SpirvBuilder& builder_;
  DrawResolutionScale scale_;
  spv::Id type_uint_;
};

}
}

#endif
