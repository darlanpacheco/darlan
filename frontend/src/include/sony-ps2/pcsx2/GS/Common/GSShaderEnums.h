

#pragma once

namespace GSShader {

enum class VSExpand : uint8_t
{
	None        = 0,
	Point       = 1,
	Line        = 2,
	Sprite      = 3,
	LineAA1     = 4,
	TriangleAA1 = 5,
};

enum class PS_ATST : uint32_t
{
	NONE = 0,
	LEQUAL = 1,
	GEQUAL = 2,
	EQUAL = 3,
	NOTEQUAL = 4
};

enum class PS_AFAIL : uint32_t
{
	KEEP = 0,
	FB_ONLY = 1,
	ZB_ONLY = 2,
	RGB_ONLY = 3,
	RGB_ONLY_DSB = 4,
	RGB_ONLY_SW_Z = 5,
};

enum class ZTST : uint32_t
{
	NEVER   = 0,
	ALWAYS  = 1,
	GEQUAL  = 2,
	GREATER = 3,
};

enum class PS_AA1 : uint32_t
{
	NONE          = 0,
	LINE          = 1,
	TRIANGLE      = 2,
	TRIANGLE_SW_Z = 3,
};

enum class PS_ROV_DEPTH : uint32_t
{
	NONE = 0,
	READ_WRITE = 1,
	READ_ONLY = 2,
};

#if defined(__METAL_VERSION__)
	#define CONSTANT constant
#else
	#define CONSTANT 
#endif

static constexpr CONSTANT int PRIMID_MAX = (1 << 24) - 1;
static constexpr CONSTANT int PRIMID_MIN = -1;

#undef CONSTANT

}
