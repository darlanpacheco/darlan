#ifndef SCALING_H_
#define SCALING_H_

int scale_down(int value)
{
	if ((SCALING_FACTOR & (SCALING_FACTOR - 1)) == 0)
		return value >> findMSB(SCALING_FACTOR);
	return (value - ((value >> 31) & (SCALING_FACTOR - 1))) / SCALING_FACTOR;
}

ivec2 scale_down(ivec2 value)
{
	return ivec2(scale_down(value.x), scale_down(value.y));
}

ivec3 scale_down(ivec3 value)
{
	return ivec3(scale_down(value.xy), scale_down(value.z));
}

ivec4 scale_down(ivec4 value)
{
	return ivec4(scale_down(value.xy), scale_down(value.zw));
}

#endif
