#ifndef STORE_SPAN_SETUP_H_
#define STORE_SPAN_SETUP_H_

void store_span_setup(uint index, SpanSetup setup)
{
#if SMALL_TYPES
	span_setups.elems[index] = setup;
#else
	span_setups.elems[index].rgba = setup.rgba;
	span_setups.elems[index].stzw = setup.stzw;
	span_setups.elems[index].xleft = mem_u16x4(uvec4(setup.xleft));
	span_setups.elems[index].xright = mem_u16x4(uvec4(setup.xright));
	span_setups.elems[index].interpolation_base_x = setup.interpolation_base_x;
	span_setups.elems[index].start_x = setup.start_x;
	span_setups.elems[index].end_x = setup.end_x;
	span_setups.elems[index].lodlength = mem_i16(setup.lodlength);
	span_setups.elems[index].valid_line = mem_u16(setup.valid_line);
#endif
}

#endif
