#ifndef CLAMPING_H_
#define CLAMPING_H_

#if SMALL_TYPES && 0

i16x4 clamp_9bit_notrunc(i16x4 color)
{

	color -= I16_C(0x80);

	color <<= I16_C(7);
	color >>= I16_C(7);
	color += I16_C(0x80);
	return clamp(color, i16x4(0), i16x4(0xff));
}
#else
i16x4 clamp_9bit_notrunc(ivec4 color)
{

	color -= 0x80;

	color = bitfieldExtract(color, 0, 9);
	color += 0x80;
	return i16x4(clamp(color, ivec4(0), ivec4(0xff)));
}
#endif

u8x4 clamp_9bit(i16x4 color)
{
	return u8x4(clamp_9bit_notrunc(color));
}

int clamp_9bit(int color)
{
	return clamp(bitfieldExtract(color - 0x80, 0, 9) + 0x80, 0, 0xff);
}

int clamp_z(int z)
{

	z -= (1 << 17);
	z <<= (31 - 18);
	z >>= (31 - 18);
	z += (1 << 17);

	return clamp(z, 0, 0x3ffff);
}

#endif
