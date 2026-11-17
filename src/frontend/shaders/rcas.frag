#version 450

layout(set = 0, binding = 0) uniform sampler2D source;

layout(push_constant) uniform Constants {
    vec2 input_size;
    vec2 output_size;
    vec2 offset;
    float sharpness;
    float padding;
} constants;

layout(location = 0) out vec4 color;

const float lobe_limit = 0.25 - 1.0 / 16.0;

vec3 fetch(ivec2 position) {
    ivec2 limit = ivec2(constants.input_size) - 1;
    return texelFetch(source, clamp(position, ivec2(0), limit), 0).rgb;
}

void main() {
    ivec2 position = ivec2(floor(gl_FragCoord.xy - constants.offset));

    vec3 color_b = fetch(position + ivec2(0, -1));
    vec3 color_d = fetch(position + ivec2(-1, 0));
    vec3 color_e = fetch(position);
    vec3 color_f = fetch(position + ivec2(1, 0));
    vec3 color_h = fetch(position + ivec2(0, 1));

    vec3 minimum = min(min(color_b, color_d), min(color_f, color_h));
    vec3 maximum = max(max(color_b, color_d), max(color_f, color_h));

    vec3 hit_minimum = minimum / max(4.0 * maximum, vec3(1.0 / 65536.0));
    vec3 hit_maximum = (1.0 - maximum) / min(4.0 * minimum - 4.0, vec3(-1.0 / 65536.0));
    vec3 lobe_color = max(-hit_minimum, hit_maximum);

    float lobe = max(-lobe_limit, min(max(lobe_color.r, max(lobe_color.g, lobe_color.b)), 0.0)) * constants.sharpness;
    float lobe_scale = 1.0 / (4.0 * lobe + 1.0);

    color = vec4((lobe * (color_b + color_d + color_f + color_h) + color_e) * lobe_scale, 1.0);
}
