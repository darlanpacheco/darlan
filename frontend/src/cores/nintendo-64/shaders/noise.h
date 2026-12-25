#ifndef NOISE_H_
#define NOISE_H_

u16 seeded_noise = U16_C(0);

void reseed_noise(uint x, uint y, uint primitive_offset)
{
	const uint NOISE_PRIME = 1103515245u;
	uvec3 seed = uvec3(x, y, primitive_offset);
	seed = ((seed >> 8u) ^ seed.yzx) * NOISE_PRIME;
	seed = ((seed >> 8u) ^ seed.yzx) * NOISE_PRIME;
	seed = ((seed >> 8u) ^ seed.yzx) * NOISE_PRIME;
	seeded_noise = u16(seed.x >> 16u);
}

i16 noise_get_combiner()
{
	return i16(((seeded_noise & U16_C(7u)) << U16_C(6u)) | U16_C(0x20u));
}

int noise_get_dither_alpha()
{
	return int(seeded_noise & U16_C(7u));
}

int noise_get_dither_color()
{

	return int(seeded_noise & U16_C(0x1ff));
}

u8 noise_get_blend_threshold()
{
	return u8(seeded_noise & U16_C(0xffu));
}

uvec3 noise_get_full_gamma_dither()
{
	uint seed = seeded_noise;
	return uvec3(seed & 0x3f, (seed >> 6u) & 0x3f, ((seed >> 9u) & 0x38) | (seed & 7u));
}

uvec3 noise_get_partial_gamma_dither()
{
	return (uvec3(seeded_noise) >> uvec3(0, 1, 2)) & 1u;
}

#endif
