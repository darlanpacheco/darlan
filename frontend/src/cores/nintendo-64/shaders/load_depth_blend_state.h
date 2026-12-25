#ifndef LOAD_DEPTH_BLEND_STATE_H_
#define LOAD_DEPTH_BLEND_STATE_H_

DepthBlendState load_depth_blend_state(uint index)
{
#if SMALL_TYPES
	return depth_blend_state.elems[index];
#else
	return DepthBlendState(
			u8x4(depth_blend_state.elems[index].blend_modes0),
			u8x4(depth_blend_state.elems[index].blend_modes1),
			depth_blend_state.elems[index].flags,
			u8(depth_blend_state.elems[index].coverage_mode),
			u8(depth_blend_state.elems[index].z_mode),
			u8(0), u8(0));
#endif
}

#endif
