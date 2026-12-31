
#version 460 core

layout (push_constant) uniform PushConstants {
    vec4 clear_depth;
};

void main() {
    gl_FragDepth = clear_depth.x;
}
