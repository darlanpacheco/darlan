#define ENDIAN_8IN16 1u
#define ENDIAN_8IN32 2u
#define ENDIAN_16IN32 3u
#define ENDIAN_8IN64 4u
#define ENDIAN_8IN128 5u

uvec4 endian_swap_16(uvec4 value, uint endian) {
    if (endian == ENDIAN_8IN16) {
        value = ((value & 0x00FF00FFu) << 8u) | ((value & 0xFF00FF00u) >> 8u);
    }
    return value;
}

uvec4 endian_swap_32(uvec4 value, uint endian) {
    if (endian == ENDIAN_8IN16 || endian == ENDIAN_8IN32) {
        value = ((value & 0x00FF00FFu) << 8u) | ((value & 0xFF00FF00u) >> 8u);
    }
    if (endian == ENDIAN_8IN32 || endian == ENDIAN_16IN32) {
        value = (value << 16u) | (value >> 16u);
    }
    return value;
}

uvec4 endian_swap_64(uvec4 value, uint endian) {
    if (endian == ENDIAN_8IN64) {
        value = value.yxwz;
        endian = ENDIAN_8IN32;
    }
    return endian_swap_32(value, endian);
}

uvec4 endian_swap_128(uvec4 value, uint endian) {
    if (endian == ENDIAN_8IN128) {
        value = value.wzyx;
        endian = ENDIAN_8IN32;
    }
    return endian_swap_64(value, endian);
}
