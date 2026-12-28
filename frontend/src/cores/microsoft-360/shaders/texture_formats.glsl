#include "half.glsl"

uvec4 r5g5b5a1_to_b5g5r5a1(uvec4 texels) {
    return (texels & 0x83E083E0u) | ((texels & 0x001F001Fu) << 10u) | ((texels & 0x7C007C00u) >> 10u);
}

uvec4 r5g6b5_to_b5g6r5(uvec4 texels) {
    return (texels & 0x07E007E0u) | ((texels & 0x001F001Fu) << 11u) | ((texels & 0xF800F800u) >> 11u);
}

uvec4 r5g5b6_to_b5g6r5_rbga(uvec4 texels) {
    return ((texels & 0x001F001Fu) << 11u) | ((texels & 0xFFE0FFE0u) >> 5u);
}

uvec4 r4g4b4a4_to_a4r4g4b4(uvec4 texels) {
    return ((texels & 0x0FFF0FFFu) << 4u) | ((texels & 0xF000F000u) >> 12u);
}

uvec4 r10g11b11_unorm_to_rgba16(uvec2 texels) {
    uvec4 result = (((texels.xxyy >> uvec4(0u, 21u, 0u, 21u)) & uvec4(1023u, 2047u, 1023u, 2047u)) << uvec4(6u, 5u, 6u, 5u)) |
        ((texels.xxyy >> uvec4(4u, 27u, 4u, 27u)) & uvec4(63u, 31u, 63u, 31u));
    result.xz |= ((texels & (2047u << 10u)) << 11u) | (texels & (31u << 16u));
    result.yw |= 0xFFFF0000u;
    return result;
}

uvec4 r11g11b10_unorm_to_rgba16(uvec2 texels) {
    uvec4 result = (((texels.xxyy >> uvec4(0u, 22u, 0u, 22u)) & uvec4(2047u, 1023u, 2047u, 1023u)) << uvec4(5u, 6u, 5u, 6u)) |
        ((texels.xxyy >> uvec4(6u, 26u, 6u, 26u)) & uvec4(31u, 63u, 31u, 63u));
    result.xz |= ((texels & (2047u << 11u)) << 10u) | ((texels & (31u << 17u)) >> 1u);
    result.yw |= 0xFFFF0000u;
    return result;
}

uvec2 snorm_to_snorm16(uvec2 value, uint bits) {
    uint sign_bit = 1u << (bits - 1u);
    uint mask = (1u << bits) - 1u;
    uvec2 signs = value >> (bits - 1u);
    bvec2 is_negative = notEqual(signs, uvec2(0u));
    value = mix(value, uvec2(sign_bit + 1u), equal(value, uvec2(sign_bit)));
    value = (value ^ mix(uvec2(0u), uvec2(mask), is_negative)) + signs;
    value = (value << (16u - bits)) | (value >> (2u * bits - 17u));
    return (value ^ mix(uvec2(0u), uvec2(0xFFFFu), is_negative)) + signs;
}

uvec4 r10g11b11_snorm_to_rgba16(uvec2 texels) {
    return uvec4(snorm_to_snorm16(texels & 1023u, 10u) | (snorm_to_snorm16((texels >> 10u) & 2047u, 11u) << 16u),
        snorm_to_snorm16(texels >> 21u, 11u) | 0x7FFF0000u).xzyw;
}

uvec4 r11g11b10_snorm_to_rgba16(uvec2 texels) {
    return uvec4(snorm_to_snorm16(texels & 2047u, 11u) | (snorm_to_snorm16((texels >> 11u) & 2047u, 11u) << 16u),
        snorm_to_snorm16(texels >> 22u, 10u) | 0x7FFF0000u).xzyw;
}

uvec4 rg16_to_half(vec4 r, vec4 g) {
    return uvec4(pack_half(vec2(r.x, g.x)), pack_half(vec2(r.y, g.y)), pack_half(vec2(r.z, g.z)), pack_half(vec2(r.w, g.w)));
}

uvec4 rg16_unorm_to_half(uvec4 texels) {
    return rg16_to_half(vec4(texels & 0xFFFFu) * (1.0 / 65535.0), vec4(texels >> 16u) * (1.0 / 65535.0));
}

uvec4 rg16_snorm_to_half(uvec4 texels) {
    return rg16_to_half(max(vec4(-1.0), vec4(ivec4(texels) << 16 >> 16) * (1.0 / 32767.0)),
        max(vec4(-1.0), vec4(ivec4(texels) >> 16) * (1.0 / 32767.0)));
}

uvec4 depth_float20e4_to_float32(uvec4 texels) {
    uvec4 depth = texels >> 8u;
    uvec4 mantissa = depth & 0xFFFFFu;
    uvec4 exponent = depth >> 20u;
    bvec4 is_denormalized = equal(exponent, uvec4(0u));
    uvec4 leading_zeros = uvec4(20u) - uvec4(findMSB(mantissa));
    exponent = mix(exponent, uvec4(1u) - leading_zeros, is_denormalized);
    mantissa = mix(mantissa, (mantissa << leading_zeros) & 0xFFFFFu, is_denormalized);
    return mix(((exponent + 112u) << 23u) | (mantissa << 3u), uvec4(0u), equal(depth, uvec4(0u)));
}

uvec4 depth_unorm24_to_float32(uvec4 texels) {
    uvec4 depth = texels >> 8u;
    return floatBitsToUint(vec4(depth + (depth >> 23u)) * (1.0 / 16777216.0));
}
