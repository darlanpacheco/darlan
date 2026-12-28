#if RESOLVE_PIXEL_COUNT == 4
#define RESOLVE_PIXELS mat4
#define PIXEL_BITS uvec4
#define EACH_PIXEL(unpack) mat4(unpack(x), unpack(y), unpack(z), unpack(w))
#else
#define RESOLVE_PIXELS mat2x4
#define PIXEL_BITS uvec2
#define EACH_PIXEL(unpack) mat2x4(unpack(x), unpack(y))
#endif

#include "resolve_average.glsl"

PIXEL_BITS sample_addresses;

PIXEL_BITS source_addresses(ResolveInfo info, uvec2 pixel_index, uint sample_index) {
#define SOURCE_ADDRESS(x) source_address(info, pixel_index + uvec2(x, 0u), sample_index, false)
#if RESOLVE_PIXEL_COUNT == 4
    return uvec4(SOURCE_ADDRESS(0u), SOURCE_ADDRESS(1u), SOURCE_ADDRESS(2u), SOURCE_ADDRESS(3u));
#else
    return uvec2(SOURCE_ADDRESS(0u), SOURCE_ADDRESS(1u));
#endif
}

PIXEL_BITS load_dwords(PIXEL_BITS addresses) {
#if RESOLVE_PIXEL_COUNT == 4
    return uvec4(load_edram(addresses.x), load_edram(addresses.y), load_edram(addresses.z), load_edram(addresses.w));
#else
    return uvec2(load_edram(addresses.x), load_edram(addresses.y));
#endif
}

vec4 unpack_8_8_8_8(uint bits) {
    return vec4((uvec4(bits) >> uvec4(0u, 8u, 16u, 24u)) & 255u) * (1.0 / 255.0);
}

vec4 unpack_2_10_10_10(uint bits) {
    return vec4((uvec4(bits) >> uvec4(0u, 10u, 20u, 30u)) & uvec4(1023u, 1023u, 1023u, 3u)) *
        vec4(1.0 / 1023.0, 1.0 / 1023.0, 1.0 / 1023.0, 1.0 / 3.0);
}

vec4 unpack_2_10_10_10_float(uint bits) {
    uvec3 rgb = (uvec3(bits) >> uvec3(0u, 10u, 20u)) & 0x3FFu;
    uvec3 mantissa = rgb & 0x7Fu;
    uvec3 exponent = rgb >> 7u;
    bvec3 is_denormalized = equal(exponent, uvec3(0u));
    uvec3 leading_zeros = uvec3(7u) - uvec3(findMSB(mantissa));
    exponent = mix(exponent, uvec3(1u) - leading_zeros, is_denormalized);
    mantissa = mix(mantissa, (mantissa << leading_zeros) & 0x7Fu, is_denormalized);
    uvec3 float_bits = mix(((exponent + 124u) << 23u) | (mantissa << 16u), uvec3(0u), equal(rgb, uvec3(0u)));
    return vec4(uintBitsToFloat(float_bits), float(bits >> 30u) * (1.0 / 3.0));
}

vec4 unpack_16_16(uint bits) {
    return vec4(vec2(ivec2(int(bits)) << ivec2(16, 0) >> 16) * (1.0 / 1024.0), 0.0, 0.0);
}

vec4 unpack_16_16_16_16(uvec2 bits) {
    return vec4(ivec2(bits).xxyy << ivec4(16, 0, 16, 0) >> 16) * (1.0 / 1024.0);
}

RESOLVE_PIXELS unpack_32bpp(PIXEL_BITS bits, uint format) {
    switch (format) {
        case COLOR_8_8_8_8:
        case COLOR_8_8_8_8_GAMMA:
#define UNPACK(i) unpack_8_8_8_8(bits.i)
            return EACH_PIXEL(UNPACK);
#undef UNPACK
        case COLOR_2_10_10_10:
        case COLOR_2_10_10_10_AS_10_10_10_10:
#define UNPACK(i) unpack_2_10_10_10(bits.i)
            return EACH_PIXEL(UNPACK);
#undef UNPACK
        case COLOR_2_10_10_10_FLOAT:
        case COLOR_2_10_10_10_FLOAT_AS_16_16_16_16:
#define UNPACK(i) unpack_2_10_10_10_float(bits.i)
            return EACH_PIXEL(UNPACK);
#undef UNPACK
        case COLOR_16_16:
#define UNPACK(i) unpack_16_16(bits.i)
            return EACH_PIXEL(UNPACK);
#undef UNPACK
        case COLOR_16_16_FLOAT:
#define UNPACK(i) vec4(unpack_half(bits.i), 0.0, 0.0)
            return EACH_PIXEL(UNPACK);
#undef UNPACK
        default:
#define UNPACK(i) vec4(uintBitsToFloat(bits.i), 0.0, 0.0, 0.0)
            return EACH_PIXEL(UNPACK);
#undef UNPACK
    }
}

RESOLVE_PIXELS unpack_64bpp(PIXEL_BITS low, PIXEL_BITS high, uint format) {
    switch (format) {
        case COLOR_16_16_16_16:
#define UNPACK(i) unpack_16_16_16_16(uvec2(low.i, high.i))
            return EACH_PIXEL(UNPACK);
#undef UNPACK
        case COLOR_16_16_16_16_FLOAT:
#define UNPACK(i) vec4(unpack_half(low.i), unpack_half(high.i))
            return EACH_PIXEL(UNPACK);
#undef UNPACK
        default:
#define UNPACK(i) vec4(uintBitsToFloat(uvec2(low.i, high.i)), 0.0, 0.0)
            return EACH_PIXEL(UNPACK);
#undef UNPACK
    }
}

RESOLVE_PIXELS load_samples(ResolveInfo info, ResolveDestInfo dest_info, uint offset_bytes) {
    PIXEL_BITS addresses = sample_addresses + offset_bytes;
    RESOLVE_PIXELS pixels;
    if (info.edram_format_ints_log2 != 0u) {
        pixels = unpack_64bpp(load_dwords(addresses), load_dwords(addresses + 4u), info.edram_format);
    } else {
        pixels = unpack_32bpp(load_dwords(addresses), info.edram_format);
    }
    if (source_uses_pwl_gamma(info)) {
        pixels[0].rgb = pwl_gamma_to_linear_3(pixels[0].rgb);
        pixels[1].rgb = pwl_gamma_to_linear_3(pixels[1].rgb);
#if RESOLVE_PIXEL_COUNT == 4
        pixels[2].rgb = pwl_gamma_to_linear_3(pixels[2].rgb);
        pixels[3].rgb = pwl_gamma_to_linear_3(pixels[3].rgb);
#endif
    }
    return pixels;
}

vec4 weigh_gamma_pixel(vec4 sum, float sample_weight, float exp_bias_factor, float exp_bias_sum) {
    return vec4(average_pwl_gamma_3(sum.rgb, sample_weight) * exp_bias_factor, sum.a * exp_bias_sum);
}

RESOLVE_PIXELS weigh_gamma_samples(RESOLVE_PIXELS sum, float sample_weight, float exp_bias_factor, float exp_bias_sum) {
    sum[0] = weigh_gamma_pixel(sum[0], sample_weight, exp_bias_factor, exp_bias_sum);
    sum[1] = weigh_gamma_pixel(sum[1], sample_weight, exp_bias_factor, exp_bias_sum);
#if RESOLVE_PIXEL_COUNT == 4
    sum[2] = weigh_gamma_pixel(sum[2], sample_weight, exp_bias_factor, exp_bias_sum);
    sum[3] = weigh_gamma_pixel(sum[3], sample_weight, exp_bias_factor, exp_bias_sum);
#endif
    return sum;
}

RESOLVE_PIXELS load_colors(ResolveInfo info, ResolveDestInfo dest_info, uvec2 pixel_index) {
    sample_addresses = source_addresses(info, pixel_index, first_sample_index(dest_info.sample_select));
    RESOLVE_PIXELS pixels = load_average(info, dest_info, source_uses_pwl_gamma(info));
    if (dest_info.swap) {
        pixels[0] = pixels[0].bgra;
        pixels[1] = pixels[1].bgra;
#if RESOLVE_PIXEL_COUNT == 4
        pixels[2] = pixels[2].bgra;
        pixels[3] = pixels[3].bgra;
#endif
    }
    return pixels;
}
