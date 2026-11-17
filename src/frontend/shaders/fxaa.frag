#version 450

layout(set = 0, binding = 0) uniform sampler2D source;

layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 color;

const float reduce_minimum = 1.0 / 128.0;
const float reduce_multiplier = 1.0 / 8.0;
const float span_maximum = 8.0;
const vec3 luma = vec3(0.299, 0.587, 0.114);

void main() {
    vec2 texel = 1.0 / vec2(textureSize(source, 0));

    vec3 color_north_west = texture(source, uv + vec2(-1.0, -1.0) * texel).rgb;
    vec3 color_north_east = texture(source, uv + vec2(1.0, -1.0) * texel).rgb;
    vec3 color_south_west = texture(source, uv + vec2(-1.0, 1.0) * texel).rgb;
    vec3 color_south_east = texture(source, uv + vec2(1.0, 1.0) * texel).rgb;
    vec3 color_middle = texture(source, uv).rgb;

    float luma_north_west = dot(color_north_west, luma);
    float luma_north_east = dot(color_north_east, luma);
    float luma_south_west = dot(color_south_west, luma);
    float luma_south_east = dot(color_south_east, luma);
    float luma_middle = dot(color_middle, luma);

    float luma_minimum = min(luma_middle, min(min(luma_north_west, luma_north_east), min(luma_south_west, luma_south_east)));
    float luma_maximum = max(luma_middle, max(max(luma_north_west, luma_north_east), max(luma_south_west, luma_south_east)));

    vec2 direction;
    direction.x = -((luma_north_west + luma_north_east) - (luma_south_west + luma_south_east));
    direction.y = (luma_north_west + luma_south_west) - (luma_north_east + luma_south_east);

    float direction_reduce = max((luma_north_west + luma_north_east + luma_south_west + luma_south_east) * 0.25 * reduce_multiplier, reduce_minimum);
    float direction_scale = 1.0 / (min(abs(direction.x), abs(direction.y)) + direction_reduce);
    direction = clamp(direction * direction_scale, vec2(-span_maximum), vec2(span_maximum)) * texel;

    vec3 color_a = 0.5 * (texture(source, uv + direction * (1.0 / 3.0 - 0.5)).rgb + texture(source, uv + direction * (2.0 / 3.0 - 0.5)).rgb);
    vec3 color_b = color_a * 0.5 + 0.25 * (texture(source, uv + direction * -0.5).rgb + texture(source, uv + direction * 0.5).rgb);

    float luma_b = dot(color_b, luma);

    if (luma_b < luma_minimum || luma_b > luma_maximum) {
        color = vec4(color_a, 1.0);
    } else {
        color = vec4(color_b, 1.0);
    }
}
