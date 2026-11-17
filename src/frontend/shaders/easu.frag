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

float get_luma(vec3 value) {
    return value.b * 0.5 + (value.r * 0.5 + value.g);
}

void set_direction(inout vec2 direction, inout float len, float weight, float luma_a, float luma_b, float luma_c, float luma_d, float luma_e) {
    float length_x = 1.0 / max(max(abs(luma_d - luma_c), abs(luma_c - luma_b)), 1.0 / 32768.0);
    float direction_x = luma_d - luma_b;
    direction.x += direction_x * weight;
    length_x = clamp(abs(direction_x) * length_x, 0.0, 1.0);
    length_x *= length_x;
    len += length_x * weight;

    float length_y = 1.0 / max(max(abs(luma_e - luma_c), abs(luma_c - luma_a)), 1.0 / 32768.0);
    float direction_y = luma_e - luma_a;
    direction.y += direction_y * weight;
    length_y = clamp(abs(direction_y) * length_y, 0.0, 1.0);
    length_y *= length_y;
    len += length_y * weight;
}

void tap(inout vec3 accumulated_color, inout float accumulated_weight, vec2 offset, vec2 direction, vec2 len, float lobe, float clip, vec3 value) {
    vec2 rotated;
    rotated.x = offset.x * direction.x + offset.y * direction.y;
    rotated.y = offset.x * -direction.y + offset.y * direction.x;
    rotated *= len;

    float distance_2 = min(rotated.x * rotated.x + rotated.y * rotated.y, clip);
    float weight_b = 2.0 / 5.0 * distance_2 - 1.0;
    float weight_a = lobe * distance_2 - 1.0;
    weight_b *= weight_b;
    weight_a *= weight_a;
    weight_b = 25.0 / 16.0 * weight_b - (25.0 / 16.0 - 1.0);

    float weight = weight_b * weight_a;
    accumulated_color += value * weight;
    accumulated_weight += weight;
}

void main() {
    vec2 ratio = constants.input_size / constants.output_size;
    vec2 texel = 1.0 / constants.input_size;
    vec2 pixel = floor(gl_FragCoord.xy - constants.offset);

    vec2 position = pixel * ratio + (0.5 * ratio - 0.5);
    vec2 base = floor(position);
    position -= base;

    vec2 point_0 = (base + vec2(1.0, -1.0)) * texel;
    vec2 point_1 = point_0 + vec2(-1.0, 2.0) * texel;
    vec2 point_2 = point_0 + vec2(1.0, 2.0) * texel;
    vec2 point_3 = point_0 + vec2(0.0, 4.0) * texel;

    vec4 bczz_r = textureGather(source, point_0, 0);
    vec4 bczz_g = textureGather(source, point_0, 1);
    vec4 bczz_b = textureGather(source, point_0, 2);
    vec4 ijfe_r = textureGather(source, point_1, 0);
    vec4 ijfe_g = textureGather(source, point_1, 1);
    vec4 ijfe_b = textureGather(source, point_1, 2);
    vec4 klhg_r = textureGather(source, point_2, 0);
    vec4 klhg_g = textureGather(source, point_2, 1);
    vec4 klhg_b = textureGather(source, point_2, 2);
    vec4 zzon_r = textureGather(source, point_3, 0);
    vec4 zzon_g = textureGather(source, point_3, 1);
    vec4 zzon_b = textureGather(source, point_3, 2);

    vec3 color_b = vec3(bczz_r.x, bczz_g.x, bczz_b.x);
    vec3 color_c = vec3(bczz_r.y, bczz_g.y, bczz_b.y);
    vec3 color_i = vec3(ijfe_r.x, ijfe_g.x, ijfe_b.x);
    vec3 color_j = vec3(ijfe_r.y, ijfe_g.y, ijfe_b.y);
    vec3 color_f = vec3(ijfe_r.z, ijfe_g.z, ijfe_b.z);
    vec3 color_e = vec3(ijfe_r.w, ijfe_g.w, ijfe_b.w);
    vec3 color_k = vec3(klhg_r.x, klhg_g.x, klhg_b.x);
    vec3 color_l = vec3(klhg_r.y, klhg_g.y, klhg_b.y);
    vec3 color_h = vec3(klhg_r.z, klhg_g.z, klhg_b.z);
    vec3 color_g = vec3(klhg_r.w, klhg_g.w, klhg_b.w);
    vec3 color_o = vec3(zzon_r.z, zzon_g.z, zzon_b.z);
    vec3 color_n = vec3(zzon_r.w, zzon_g.w, zzon_b.w);

    float luma_b = get_luma(color_b);
    float luma_c = get_luma(color_c);
    float luma_e = get_luma(color_e);
    float luma_f = get_luma(color_f);
    float luma_g = get_luma(color_g);
    float luma_h = get_luma(color_h);
    float luma_i = get_luma(color_i);
    float luma_j = get_luma(color_j);
    float luma_k = get_luma(color_k);
    float luma_l = get_luma(color_l);
    float luma_n = get_luma(color_n);
    float luma_o = get_luma(color_o);

    vec2 direction = vec2(0.0);
    float len = 0.0;

    set_direction(direction, len, (1.0 - position.x) * (1.0 - position.y), luma_b, luma_e, luma_f, luma_g, luma_j);
    set_direction(direction, len, position.x * (1.0 - position.y), luma_c, luma_f, luma_g, luma_h, luma_k);
    set_direction(direction, len, (1.0 - position.x) * position.y, luma_f, luma_i, luma_j, luma_k, luma_n);
    set_direction(direction, len, position.x * position.y, luma_g, luma_j, luma_k, luma_l, luma_o);

    float direction_squared = direction.x * direction.x + direction.y * direction.y;
    if (direction_squared < 1.0 / 32768.0) {
        direction = vec2(1.0, 0.0);
    } else {
        direction *= inversesqrt(direction_squared);
    }

    len = len * 0.5;
    len *= len;

    float stretch = (direction.x * direction.x + direction.y * direction.y) / max(abs(direction.x), abs(direction.y));
    vec2 length_2 = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
    float lobe = 0.5 + ((1.0 / 4.0 - 0.04) - 0.5) * len;
    float clip = 1.0 / lobe;

    vec3 minimum = min(min(color_f, color_g), min(color_j, color_k));
    vec3 maximum = max(max(color_f, color_g), max(color_j, color_k));

    vec3 accumulated_color = vec3(0.0);
    float accumulated_weight = 0.0;

    tap(accumulated_color, accumulated_weight, vec2(0.0, -1.0) - position, direction, length_2, lobe, clip, color_b);
    tap(accumulated_color, accumulated_weight, vec2(1.0, -1.0) - position, direction, length_2, lobe, clip, color_c);
    tap(accumulated_color, accumulated_weight, vec2(-1.0, 1.0) - position, direction, length_2, lobe, clip, color_i);
    tap(accumulated_color, accumulated_weight, vec2(0.0, 1.0) - position, direction, length_2, lobe, clip, color_j);
    tap(accumulated_color, accumulated_weight, vec2(0.0, 0.0) - position, direction, length_2, lobe, clip, color_f);
    tap(accumulated_color, accumulated_weight, vec2(-1.0, 0.0) - position, direction, length_2, lobe, clip, color_e);
    tap(accumulated_color, accumulated_weight, vec2(1.0, 1.0) - position, direction, length_2, lobe, clip, color_k);
    tap(accumulated_color, accumulated_weight, vec2(2.0, 1.0) - position, direction, length_2, lobe, clip, color_l);
    tap(accumulated_color, accumulated_weight, vec2(2.0, 0.0) - position, direction, length_2, lobe, clip, color_h);
    tap(accumulated_color, accumulated_weight, vec2(1.0, 0.0) - position, direction, length_2, lobe, clip, color_g);
    tap(accumulated_color, accumulated_weight, vec2(1.0, 2.0) - position, direction, length_2, lobe, clip, color_o);
    tap(accumulated_color, accumulated_weight, vec2(0.0, 2.0) - position, direction, length_2, lobe, clip, color_n);

    color = vec4(min(maximum, max(minimum, accumulated_color / accumulated_weight)), 1.0);
}
