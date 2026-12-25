#ifndef VI_DEBUG_H_
#define VI_DEBUG_H_

#if defined(DEBUG_ENABLE) && DEBUG_ENABLE
#include "debug_channel.h"

void GENERIC_MESSAGE_(int line)
{
	add_debug_message(0, uvec3(gl_FragCoord.xy, 0), line);
}

void GENERIC_MESSAGE_(int line, uint v)
{
	add_debug_message(0, uvec3(gl_FragCoord.xy, 0), uvec2(line, v));
}

void GENERIC_MESSAGE_(int line, uvec2 v)
{
	add_debug_message(0, uvec3(gl_FragCoord.xy, 0), uvec3(line, v));
}

void GENERIC_MESSAGE_(int line, uvec3 v)
{
	add_debug_message(0, uvec3(gl_FragCoord.xy, 0), uvec4(line, v));
}

#define GENERIC_MESSAGE0() GENERIC_MESSAGE_(__LINE__)
#define GENERIC_MESSAGE1(a) GENERIC_MESSAGE_(__LINE__, a)
#define GENERIC_MESSAGE2(a, b) GENERIC_MESSAGE_(__LINE__, uvec2(a, b))
#define GENERIC_MESSAGE3(a, b, c) GENERIC_MESSAGE_(__LINE__, uvec3(a, b, c))
#else
#define GENERIC_MESSAGE0()
#define GENERIC_MESSAGE1(a)
#define GENERIC_MESSAGE2(a, b)
#define GENERIC_MESSAGE3(a, b, c)
#endif

#endif
