#ifndef LOAD_STATIC_RASTER_STATE_H_
#define LOAD_STATIC_RASTER_STATE_H_

StaticRasterizationState load_static_rasterization_state(uint index)
{
#if SMALL_TYPES
	return static_raster_state.elems[index];
#else
	return StaticRasterizationState(
			u8x4(static_raster_state.elems[index].combiner_inputs_rgb0),
			u8x4(static_raster_state.elems[index].combiner_inputs_alpha0),
			u8x4(static_raster_state.elems[index].combiner_inputs_rgb1),
			u8x4(static_raster_state.elems[index].combiner_inputs_alpha1),
			static_raster_state.elems[index].flags,
			static_raster_state.elems[index].dither,
			0, 0);
#endif
}

#endif
