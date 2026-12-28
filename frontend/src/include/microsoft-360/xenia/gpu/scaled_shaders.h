#ifndef XENIA_GPU_SCALED_SHADERS_H_
#define XENIA_GPU_SCALED_SHADERS_H_

#include <cstddef>
#include <cstdint>

namespace xe {
namespace gpu {
namespace vulkan {
namespace shaders {

extern "C" {
extern const uint32_t host_depth_store_1xmsaa_cs[];
extern const size_t host_depth_store_1xmsaa_cs_size;
extern const uint32_t host_depth_store_2xmsaa_cs[];
extern const size_t host_depth_store_2xmsaa_cs_size;
extern const uint32_t host_depth_store_4xmsaa_cs[];
extern const size_t host_depth_store_4xmsaa_cs_size;
extern const uint32_t resolve_clear_32bpp_scaled_cs[];
extern const size_t resolve_clear_32bpp_scaled_cs_size;
extern const uint32_t resolve_clear_64bpp_scaled_cs[];
extern const size_t resolve_clear_64bpp_scaled_cs_size;
extern const uint32_t resolve_fast_32bpp_1x2xmsaa_scaled_cs[];
extern const size_t resolve_fast_32bpp_1x2xmsaa_scaled_cs_size;
extern const uint32_t resolve_fast_32bpp_4xmsaa_scaled_cs[];
extern const size_t resolve_fast_32bpp_4xmsaa_scaled_cs_size;
extern const uint32_t resolve_fast_64bpp_1x2xmsaa_scaled_cs[];
extern const size_t resolve_fast_64bpp_1x2xmsaa_scaled_cs_size;
extern const uint32_t resolve_fast_64bpp_4xmsaa_scaled_cs[];
extern const size_t resolve_fast_64bpp_4xmsaa_scaled_cs_size;
extern const uint32_t resolve_full_128bpp_scaled_cs[];
extern const size_t resolve_full_128bpp_scaled_cs_size;
extern const uint32_t resolve_full_16bpp_scaled_cs[];
extern const size_t resolve_full_16bpp_scaled_cs_size;
extern const uint32_t resolve_full_32bpp_scaled_cs[];
extern const size_t resolve_full_32bpp_scaled_cs_size;
extern const uint32_t resolve_full_64bpp_scaled_cs[];
extern const size_t resolve_full_64bpp_scaled_cs_size;
extern const uint32_t resolve_full_8bpp_scaled_cs[];
extern const size_t resolve_full_8bpp_scaled_cs_size;
extern const uint32_t texture_load_128bpb_scaled_cs[];
extern const size_t texture_load_128bpb_scaled_cs_size;
extern const uint32_t texture_load_16bpb_scaled_cs[];
extern const size_t texture_load_16bpb_scaled_cs_size;
extern const uint32_t texture_load_32bpb_scaled_cs[];
extern const size_t texture_load_32bpb_scaled_cs_size;
extern const uint32_t texture_load_64bpb_scaled_cs[];
extern const size_t texture_load_64bpb_scaled_cs_size;
extern const uint32_t texture_load_8bpb_scaled_cs[];
extern const size_t texture_load_8bpb_scaled_cs_size;
extern const uint32_t texture_load_depth_float_scaled_cs[];
extern const size_t texture_load_depth_float_scaled_cs_size;
extern const uint32_t texture_load_depth_unorm_scaled_cs[];
extern const size_t texture_load_depth_unorm_scaled_cs_size;
extern const uint32_t texture_load_r10g11b11_rgba16_scaled_cs[];
extern const size_t texture_load_r10g11b11_rgba16_scaled_cs_size;
extern const uint32_t texture_load_r10g11b11_rgba16_snorm_scaled_cs[];
extern const size_t texture_load_r10g11b11_rgba16_snorm_scaled_cs_size;
extern const uint32_t texture_load_r11g11b10_rgba16_scaled_cs[];
extern const size_t texture_load_r11g11b10_rgba16_scaled_cs_size;
extern const uint32_t texture_load_r11g11b10_rgba16_snorm_scaled_cs[];
extern const size_t texture_load_r11g11b10_rgba16_snorm_scaled_cs_size;
extern const uint32_t texture_load_r16_snorm_float_scaled_cs[];
extern const size_t texture_load_r16_snorm_float_scaled_cs_size;
extern const uint32_t texture_load_r16_unorm_float_scaled_cs[];
extern const size_t texture_load_r16_unorm_float_scaled_cs_size;
extern const uint32_t texture_load_r4g4b4a4_a4r4g4b4_scaled_cs[];
extern const size_t texture_load_r4g4b4a4_a4r4g4b4_scaled_cs_size;
extern const uint32_t texture_load_r5g5b5a1_b5g5r5a1_scaled_cs[];
extern const size_t texture_load_r5g5b5a1_b5g5r5a1_scaled_cs_size;
extern const uint32_t texture_load_r5g5b6_b5g6r5_swizzle_rbga_scaled_cs[];
extern const size_t texture_load_r5g5b6_b5g6r5_swizzle_rbga_scaled_cs_size;
extern const uint32_t texture_load_r5g6b5_b5g6r5_scaled_cs[];
extern const size_t texture_load_r5g6b5_b5g6r5_scaled_cs_size;
extern const uint32_t texture_load_rg16_snorm_float_scaled_cs[];
extern const size_t texture_load_rg16_snorm_float_scaled_cs_size;
extern const uint32_t texture_load_rg16_unorm_float_scaled_cs[];
extern const size_t texture_load_rg16_unorm_float_scaled_cs_size;
extern const uint32_t texture_load_rgba16_snorm_float_scaled_cs[];
extern const size_t texture_load_rgba16_snorm_float_scaled_cs_size;
extern const uint32_t texture_load_rgba16_unorm_float_scaled_cs[];
extern const size_t texture_load_rgba16_unorm_float_scaled_cs_size;
}

}
}
}
}

#endif
