#ifndef LOAD_SCISSOR_STATE_H_
#define LOAD_SCISSOR_STATE_H_

ScissorState load_scissor_state(uint index)
{
	ivec4 values = scissor_state.elems[index];
	return ScissorState(values.x, values.y, values.z, values.w);
}

#endif
