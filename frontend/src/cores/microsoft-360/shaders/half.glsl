#extension GL_EXT_shader_explicit_arithmetic_types_int16 : require
#extension GL_EXT_shader_explicit_arithmetic_types_float16 : require

uint pack_half(vec2 value) {
    return uint(float16BitsToUint16(float16_t(value.x))) | (uint(float16BitsToUint16(float16_t(value.y))) << 16u);
}

vec2 unpack_half(uint bits) {
    return vec2(uint16BitsToFloat16(u16vec2(uvec2(bits) >> uvec2(0u, 16u))));
}
