#ifndef DEPTH_TEST_H_
#define DEPTH_TEST_H_

#include "z_encode.h"

const int Z_MODE_OPAQUE = 0;
const int Z_MODE_INTERPENETRATING = 1;
const int Z_MODE_TRANSPARENT = 2;
const int Z_MODE_DECAL = 3;

int combine_dz(int dz)
{

	if (dz != 0)
		dz = 1 << findMSB(dz);
	return dz;
}

bool depth_test(int z, int dz, int dz_compressed,
                u16 current_depth, u8 current_dz,
                inout int coverage_count, int current_coverage_count,
                bool z_compare, int z_mode,
                bool force_blend, bool aa_enable,
                out bool blend_en, out bool coverage_wrap, out u8x2 blend_shift)
{
	bool depth_pass;

	if (z_compare)
	{
		int memory_z = z_decompress(current_depth);
		int memory_dz = dz_decompress(current_dz);
		int precision_factor = (int(current_depth) >> 11) & 0xf;
		bool coplanar = false;

		blend_shift.x = u8(clamp(dz_compressed - current_dz, 0, 4));
		blend_shift.y = u8(clamp(current_dz - dz_compressed, 0, 4));

		if (precision_factor < 3)
		{
			if (memory_dz != 0x8000)
				memory_dz = max(memory_dz << 1, 16 >> precision_factor);
			else
			{
				coplanar = true;
				memory_dz = 0xffff;
			}
		}

		int combined_dz = combine_dz(dz | memory_dz);
		int combined_dz_interpenetrate = combined_dz;
		combined_dz <<= 3;

		bool farther = coplanar || ((z + combined_dz) >= memory_z);
		bool overflow = (coverage_count + current_coverage_count) >= 8;

		blend_en = force_blend || (!overflow && aa_enable && farther);
		coverage_wrap = overflow;

		depth_pass = false;
		bool max_z = memory_z == 0x3ffff;
		bool front = z < memory_z;
		int z_closest_possible = z - combined_dz;
		bool nearer = coplanar || (z_closest_possible <= memory_z);

		switch (z_mode)
		{
		case Z_MODE_OPAQUE:
		{

			depth_pass = max_z || (overflow ? front : nearer);
			break;
		}

		case Z_MODE_INTERPENETRATING:
		{

			if (!front || !farther || !overflow)
			{

				depth_pass = max_z || (overflow ? front : nearer);
			}
			else
			{

				combined_dz_interpenetrate = dz_compress(combined_dz_interpenetrate & 0xffff);
				int cvg_coeff = ((memory_z >> combined_dz_interpenetrate) - (z >> combined_dz_interpenetrate)) & 0xf;
				coverage_count = min((cvg_coeff * coverage_count) >> 3, 8);
				depth_pass = true;
			}
			break;
		}

		case Z_MODE_TRANSPARENT:
		{
			depth_pass = front || max_z;
			break;
		}

		case Z_MODE_DECAL:
		{

			depth_pass = farther && nearer && !max_z;
			break;
		}
		}
	}
	else
	{
		blend_shift.x = u8(0);
		blend_shift.y = u8(min(0xf - dz_compressed, 4));

		bool overflow = (coverage_count + current_coverage_count) >= 8;
		blend_en = force_blend || (!overflow && aa_enable);
		coverage_wrap = overflow;
		depth_pass = true;
	}
	return depth_pass;
}

#endif
