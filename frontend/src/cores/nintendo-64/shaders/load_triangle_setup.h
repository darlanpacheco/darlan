#ifndef LOAD_TRIANGLE_SETUP_H_
#define LOAD_TRIANGLE_SETUP_H_

TriangleSetup load_triangle_setup(uint index)
{
#if SMALL_TYPES
	return triangle_setup.elems[index];
#else
	return TriangleSetup(
			triangle_setup.elems[index].xh,
			triangle_setup.elems[index].xm,
			triangle_setup.elems[index].xl,
			i16(triangle_setup.elems[index].yh),
			i16(triangle_setup.elems[index].ym),
			triangle_setup.elems[index].dxhdy,
			triangle_setup.elems[index].dxmdy,
			triangle_setup.elems[index].dxldy,
			i16(triangle_setup.elems[index].yl),
			u8(triangle_setup.elems[index].flags),
			u8(triangle_setup.elems[index].tile));
#endif
}

#endif
