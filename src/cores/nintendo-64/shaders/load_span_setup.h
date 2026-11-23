#ifndef LOAD_SPAN_SETUP_H_
#define LOAD_SPAN_SETUP_H_

SpanSetup load_span_setup(uint index)
{
#if SMALL_TYPES
	return span_setups.elems[index];
#else
	return SpanSetup(
			span_setups.elems[index].rgba,
			span_setups.elems[index].stzw,
			u16x4(uvec4(span_setups.elems[index].xleft)),
			u16x4(uvec4(span_setups.elems[index].xright)),
			span_setups.elems[index].interpolation_base_x,
			span_setups.elems[index].start_x,
			span_setups.elems[index].end_x,
			i16(span_setups.elems[index].lodlength),
			u16(span_setups.elems[index].valid_line));
#endif
}

#endif
