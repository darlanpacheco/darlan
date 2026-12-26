#ifndef INTERPOLATION_H_
#define INTERPOLATION_H_

#include "data_structures.h"
#include "clamping.h"
#include "perspective.h"
#include "scaling.h"

u8x4 interpolate_rgba(ivec4 rgba, ivec4 drgba_dx, ivec4 drgba_dy, int dx, int coverage)
{
	rgba += scale_down(drgba_dx & ~0x1f) * dx;

	i16x4 snapped_rgba = i16x4(rgba >> 14);

	int first_coverage = findLSB(coverage);
	i16 yoff = i16(first_coverage >> 1);
	i16 xoff = i16((first_coverage & 1) << 1) + (yoff & I16_C(1));
	snapped_rgba *= i16(4 * SCALING_FACTOR);
	snapped_rgba += xoff * i16x4(drgba_dx >> 14) + yoff * i16x4(drgba_dy >> 14);
	snapped_rgba = i16x4(scale_down(ivec4(snapped_rgba >> I16_C(4))));
	return clamp_9bit(snapped_rgba);
}

void interpolate_st_copy(SpanSetup span, ivec4 dstzw_dx, int x, bool perspective, bool flip,
                         out ivec2 st, out int s_offset)
{
	int dx = flip ? (x - span.start_x) : (span.end_x - x);

	dx = scale_down(dx);

	int snapped_dx = dx & global_constants.fb_info.dx_mask;
	s_offset = dx - snapped_dx;
	int lerp_dx = (dx >> global_constants.fb_info.dx_shift) * (flip ? 1 : -1);
	ivec3 stw = span.stzw.xyw + (dstzw_dx.xyw & ~0x1f) * lerp_dx;

	if (perspective)
	{
		bool st_overflow;
		st = perspective_divide(stw >> 16, st_overflow);
	}
	else
		st = no_perspective_divide(stw >> 16);
}

ivec2 interpolate_st_single(ivec4 stzw, ivec4 dstzw_dx, int dx, bool perspective)
{
	ivec3 stw = stzw.xyw + scale_down(dstzw_dx.xyw & ~0x1f) * dx;
	stw >>= 16;
	ivec2 st;

	if (perspective)
	{
		bool st_overflow;
		st = perspective_divide(stw, st_overflow);
	}
	else
		st = no_perspective_divide(stw);

	return st;
}

void interpolate_stz(ivec4 stzw, ivec4 dstzw_dx, ivec4 dstzw_dy, int dx, int coverage, bool perspective, bool uses_lod,
                     int flip_direction, out ivec2 st, out ivec2 st_dx, out ivec2 st_dy, out int z, inout bool st_overflow)
{
	ivec3 stw = stzw.xyw + scale_down(dstzw_dx.xyw & ~0x1f) * dx;
	ivec3 stw_dx, stw_dy;

	if (uses_lod)
	{
		stw_dx = stw + flip_direction * scale_down(dstzw_dx.xyw & ~0x1f);
		if (SCALING_FACTOR > 1)
			stw_dy = stw + abs(flip_direction) * scale_down(dstzw_dy.xyw & ~0x7fff);
		else
			stw_dy = stw + scale_down(dstzw_dy.xyw & ~0x7fff);
	}

	if (perspective)
	{
		st = perspective_divide(stw >> 16, st_overflow);
		if (uses_lod)
		{
			st_dx = perspective_divide(stw_dx >> 16, st_overflow);
			st_dy = perspective_divide(stw_dy >> 16, st_overflow);
		}
	}
	else
	{
		st = no_perspective_divide(stw >> 16);
		if (uses_lod)
		{
			st_dx = no_perspective_divide(stw_dx >> 16);
			st_dy = no_perspective_divide(stw_dy >> 16);
		}
	}

	z = stzw.z + dstzw_dx.z * scale_down(dx) + scale_down(dstzw_dx.z) * (dx - scale_down(dx) * SCALING_FACTOR);

	int snapped_z = z >> 10;
	int first_coverage = findLSB(coverage);
	int yoff = first_coverage >> 1;
	int xoff = ((first_coverage & 1) << 1) + (yoff & I16_C(1));
	snapped_z *= 4 * SCALING_FACTOR;
	snapped_z += xoff * (dstzw_dx.z >> 10) + yoff * (dstzw_dy.z >> 10);
	snapped_z = scale_down(snapped_z >> 5);

	z = clamp_z(snapped_z);
}

#if 0
u8x4 interpolate_rgba(TriangleSetup setup, AttributeSetup attr, int x, int y, int coverage)
{
	bool do_offset = (setup.flags & TRIANGLE_SETUP_DO_OFFSET_BIT) != 0;
	int y_interpolation_base = int(setup.yh) >> 2;
	int xh = setup.xh + (y - y_interpolation_base) * (setup.dxhdy << 2);

	ivec4 drgba_diff = ivec4(0);

	if (do_offset)
	{
		xh += 3 * setup.dxhdy;
		ivec4 drgba_deh = attr.drgba_de & ~0x1ff;
		ivec4 drgba_dyh = attr.drgba_dy & ~0x1ff;
		drgba_diff = drgba_deh - (drgba_deh >> 2) - drgba_dyh + (drgba_dyh >> 2);
	}

	int base_x = xh >> 16;
	int xfrac = (xh >> 8) & 0xff;

	ivec4 rgba = attr.rgba;
	rgba += attr.drgba_de * (y - y_interpolation_base);
	rgba = ((rgba & ~0x1ff) + drgba_diff - xfrac * ((attr.drgba_dx >> 8) & ~1)) & ~0x3ff;
	rgba += (attr.drgba_dx & ~0x1f) * (x - base_x);

	i16x4 snapped_rgba = i16x4(rgba >> 14);

	int first_coverage = findLSB(coverage);
	i16 yoff = i16(first_coverage >> 1);
	i16 xoff = i16((first_coverage & 1) << 1) + (yoff & I16_C(1));
	snapped_rgba <<= I16_C(2);
	snapped_rgba += xoff * i16x4(attr.drgba_dx >> 14) + yoff * i16x4(attr.drgba_dy >> 14);
	snapped_rgba >>= I16_C(4);
	return clamp_9bit(snapped_rgba);
}

ivec3 interpolate_stw(TriangleSetup setup, AttributeSetup attr, int x, int y)
{
	bool do_offset = (setup.flags & TRIANGLE_SETUP_DO_OFFSET_BIT) != 0;
	int y_interpolation_base = int(setup.yh) >> 2;
	int xh = setup.xh + (y - y_interpolation_base) * (setup.dxhdy << 2);

	ivec3 dstw_diff = ivec3(0);

	if (do_offset)
	{
		xh += 3 * setup.dxhdy;
		ivec3 dstw_deh = attr.dstzw_de.xyw & ~0x1ff;
		ivec3 dstw_dyh = attr.dstzw_dy.xyw & ~0x1ff;
		dstw_diff = dstw_deh - (dstw_deh >> 2) - dstw_dyh + (dstw_dyh >> 2);
	}

	int base_x = xh >> 16;
	int xfrac = (xh >> 8) & 0xff;

	ivec3 stw = attr.stzw.xyw;
	stw += attr.dstzw_de.xyw * (y - y_interpolation_base);
	stw = ((stw & ~0x1ff) + dstw_diff - xfrac * ((attr.dstzw_dx.xyw >> 8) & ~1)) & ~0x3ff;
	stw += (attr.dstzw_dx.xyw & ~0x1f) * (x - base_x);

	ivec3 snapped_stw = stw >> 16;
	return snapped_stw;
}

int interpolate_z(TriangleSetup setup, AttributeSetup attr, int x, int y, int coverage)
{
	bool do_offset = (setup.flags & TRIANGLE_SETUP_DO_OFFSET_BIT) != 0;
	int y_interpolation_base = int(setup.yh) >> 2;
	int xh = setup.xh + (y - y_interpolation_base) * (setup.dxhdy << 2);

	int dzdiff = 0;

	if (do_offset)
	{
		xh += 3 * setup.dxhdy;
		int dzdeh = attr.dstzw_de.z & ~0x1ff;
		int dzdyh = attr.dstzw_dy.z & ~0x1ff;
		dzdiff = dzdeh - (dzdeh >> 2) - dzdyh + (dzdyh >> 2);
	}

	int base_x = xh >> 16;
	int xfrac = (xh >> 8) & 0xff;
	int z = attr.stzw.z;
	z += attr.dstzw_de.z * (y - y_interpolation_base);
	z = ((z & ~0x1ff) + dzdiff - xfrac * ((attr.dstzw_dx.z >> 8) & ~1)) & ~0x3ff;
	z += attr.dstzw_dx.z * (x - base_x);

	int snapped_z = z >> 10;
	int first_coverage = findLSB(coverage);
	int yoff = first_coverage >> 1;
	int xoff = ((first_coverage & 1) << 1) + (yoff & 1s);
	snapped_z <<= 2;
	snapped_z += xoff * (attr.dstzw_dx.z >> 10) + yoff * (attr.dstzw_dy.z >> 10);
	snapped_z >>= 5;
	return clamp_z(snapped_z);
}
#endif

#endif
