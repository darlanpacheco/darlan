#version 450
layout(location = 0) in vec4 destination; // x, y, width, height in pixels
layout(location = 1) in vec4 source;      // u, v, width, height, 0..1
layout(location = 2) in vec4 color;
layout(push_constant) uniform Push { vec2 viewport; } push;
layout(location = 0) out vec2 uv;
layout(location = 1) out vec4 tint;

void main() {
    vec2 corner = vec2(gl_VertexIndex & 1, gl_VertexIndex >> 1);
    vec2 position = destination.xy + corner * destination.zw;
    gl_Position = vec4(position / push.viewport * 2.0 - 1.0, 0.0, 1.0);
    uv = source.xy + corner * source.zw;
    tint = color;
}
