#define NUMBER_SIGNED_FRACTION 1u
#define NUMBER_UNSIGNED_INTEGER 2u
#define NUMBER_SIGNED_INTEGER 3u

uint pack_fixed(float value, uint bits, uint num_format) {
    uint unsigned_max = (1u << bits) - 1u;
    uint result;
    if (num_format == NUMBER_SIGNED_FRACTION) {
        float positive_max = float((1u << (bits - 1u)) - 1u);
        result = uint(int(min(max(value, -1.0), 1.0) * positive_max + (value >= 0.0 ? 0.5 : -0.5)));
    } else if (num_format == NUMBER_UNSIGNED_INTEGER) {
        result = uint(min(max(value, 0.0), float(unsigned_max)) + 0.5);
    } else if (num_format == NUMBER_SIGNED_INTEGER) {
        int signed_min = -int(1u << (bits - 1u));
        int signed_max = int((1u << (bits - 1u)) - 1u);
        result = uint(int(min(max(value, float(signed_min)), float(signed_max)) + (value >= 0.0 ? 0.5 : -0.5)));
    } else {
        result = uint(clamp(value, 0.0, 1.0) * float(unsigned_max) + 0.5);
    }
    return result & unsigned_max;
}

uint pack_fixed_2(vec2 value, uvec2 bits, uint num_format) {
    return pack_fixed(value.x, bits.x, num_format) | (pack_fixed(value.y, bits.y, num_format) << bits.x);
}

uint pack_fixed_3(vec3 value, uvec3 bits, uint num_format) {
    return pack_fixed_2(value.xy, bits.xy, num_format) | (pack_fixed(value.z, bits.z, num_format) << (bits.x + bits.y));
}

uint pack_fixed_4(vec4 value, uvec4 bits, uint num_format) {
    return pack_fixed_3(value.xyz, bits.xyz, num_format) | (pack_fixed(value.w, bits.w, num_format) << (bits.x + bits.y + bits.z));
}
