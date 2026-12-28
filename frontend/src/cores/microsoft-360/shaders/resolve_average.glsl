#include "resolve_copy.glsl"
#include "half.glsl"

RESOLVE_PIXELS load_samples(ResolveInfo info, ResolveDestInfo dest_info, uint offset_bytes);
RESOLVE_PIXELS weigh_gamma_samples(RESOLVE_PIXELS sum, float sample_weight, float exp_bias_factor, float exp_bias_sum);

uint pwl_gamma_to_linear(uint c) {
    uint scale = c < 64u ? 1u : c < 96u ? 2u : c < 192u ? 4u : 8u;
    uint offset = c < 64u ? 0u : c < 96u ? 64u : c < 192u ? 256u : 1024u;
    uint linear = c * scale - offset;
    return linear + ((linear * scale) >> 10u);
}

vec4 pwl_gamma_to_linear_4(vec4 gamma) {
    return vec4(pwl_gamma_to_linear(uint(gamma.x * 255.0 + 0.5)), pwl_gamma_to_linear(uint(gamma.y * 255.0 + 0.5)),
        pwl_gamma_to_linear(uint(gamma.z * 255.0 + 0.5)), pwl_gamma_to_linear(uint(gamma.w * 255.0 + 0.5)));
}

vec3 pwl_gamma_to_linear_3(vec3 gamma) {
    return vec3(pwl_gamma_to_linear(uint(gamma.x * 255.0 + 0.5)), pwl_gamma_to_linear(uint(gamma.y * 255.0 + 0.5)),
        pwl_gamma_to_linear(uint(gamma.z * 255.0 + 0.5)));
}

float average_pwl_gamma(float sum, float sample_weight) {
    uint m = uint(sum * sample_weight);
    uint c = m < 64u ? m : m < 128u ? (m + 64u) >> 1u : m < 512u ? (m + 256u) >> 2u : (m + 1024u) >> 3u;
    uint n = pwl_gamma_to_linear(min(c, 255u));
    return n == 1023u ? 1.0 : float((n << 14u) | (n << 4u) | (n >> 6u)) * (1.0 / 16777216.0);
}

vec3 average_pwl_gamma_3(vec3 sum, float sample_weight) {
    return vec3(average_pwl_gamma(sum.x, sample_weight), average_pwl_gamma(sum.y, sample_weight), average_pwl_gamma(sum.z, sample_weight));
}

bool source_uses_pwl_gamma(ResolveInfo info) {
    return info.decode_pwl_gamma && info.edram_format == COLOR_8_8_8_8_GAMMA;
}

RESOLVE_PIXELS load_average(ResolveInfo info, ResolveDestInfo dest_info, bool is_gamma) {
    RESOLVE_PIXELS pixels = load_samples(info, dest_info, 0u);
    float exp_bias = dest_info.exp_bias_factor;
    if (dest_info.sample_select >= SAMPLE_SELECT_01) {
        uvec2 stride = scaled_edram_sample_stride_bytes(info.edram_format_ints_log2, info.scale);
        exp_bias = exp_bias * 0.5;
        pixels = pixels + load_samples(info, dest_info, stride.x);
        if (dest_info.sample_select >= SAMPLE_SELECT_0123) {
            exp_bias = exp_bias * 0.5;
            pixels = pixels + load_samples(info, dest_info, stride.y);
            pixels = pixels + load_samples(info, dest_info, stride.x + stride.y);
        }
    }
    if (is_gamma) {
        float sample_weight = dest_info.sample_select >= SAMPLE_SELECT_0123 ? 0.25 : dest_info.sample_select >= SAMPLE_SELECT_01 ? 0.5 : 1.0;
        return weigh_gamma_samples(pixels, sample_weight, dest_info.exp_bias_factor, exp_bias);
    }
    return pixels * exp_bias;
}
