#version 450 core

#define SAMPLER_TYPE isampler2DMS
#define TEXEL_TYPE ivec4

layout(binding = 0) uniform SAMPLER_TYPE msaa_in;

layout(push_constant) uniform PushConstants {
    ivec2 dst_offset;
    ivec2 src_offset;
    ivec2 scale;
};

layout(location = 0) out TEXEL_TYPE frag_color;

void main() {
    const ivec2 coord = ivec2(gl_FragCoord.xy) - dst_offset + src_offset;
    const ivec2 msaa_coord = coord / scale;
    const ivec2 sample_offset = coord % scale;
    const int sample_id = sample_offset.x + scale.x * sample_offset.y;
    frag_color = texelFetch(msaa_in, msaa_coord, sample_id);
}
