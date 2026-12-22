#version 450
#include "config.h"
#define FETCH_BUG 0

#extension GL_EXT_samplerless_texture_functions : require

#include "vi_debug.h"

layout(location = 0) out uvec4 FragColor;
#if defined(FETCH_BUG) && FETCH_BUG
layout(location = 1) out uvec4 FragColorFetchBug;
#endif

layout(set = 0, binding = 0) uniform mediump utexture2DArray uFetchCache;

void swap(inout uint a, inout uint b)
{
    uint tmp = a;
    a = b;
    b = tmp;
}

uint Median3(uint left, uint center, uint right)
{
    if (left < center)
        swap(left, center);
    if (center < right)
        swap(center, right);
    if (left < center)
        swap(left, center);

    return center;
}

void main()
{
    ivec2 pix = ivec2(gl_FragCoord.xy);

    uvec4 left = texelFetch(uFetchCache, ivec3(pix, 0), 0);
    uvec4 mid = texelFetchOffset(uFetchCache, ivec3(pix, 0), 0, ivec2(1, 0));
    uvec4 right = texelFetchOffset(uFetchCache, ivec3(pix, 0), 0, ivec2(2, 0));

    if ((left.a & mid.a & right.a) == 7u)
    {
        FragColor = mid;
    }
    else
    {

        uint r = Median3(left.r, mid.r, right.r);
        uint g = Median3(left.g, mid.g, right.g);
        uint b = Median3(left.b, mid.b, right.b);
        FragColor = uvec4(r, g, b, mid.a);
    }

#if defined(FETCH_BUG) && FETCH_BUG
    left = texelFetch(uFetchCache, ivec3(pix, 1), 0);
    mid = texelFetchOffset(uFetchCache, ivec3(pix, 1), 0, ivec2(1, 0));
    right = texelFetchOffset(uFetchCache, ivec3(pix, 1), 0, ivec2(2, 0));

    if ((left.a & mid.a & right.a) == 7u)
    {
        FragColorFetchBug = mid;
    }
    else
    {

        uint r = Median3(left.r, mid.r, right.r);
        uint g = Median3(left.g, mid.g, right.g);
        uint b = Median3(left.b, mid.b, right.b);
        FragColorFetchBug = uvec4(r, g, b, mid.a);
    }
#endif
}
