#ifndef LOAD_DERIVED_SETUP_H_
#define LOAD_DERIVED_SETUP_H_

DerivedSetup load_derived_setup(uint index)
{
#if SMALL_TYPES
	return derived_setup.elems[index];
#else
	return DerivedSetup(
			u8x4(derived_setup.elems[index].constant_muladd0),
			u8x4(derived_setup.elems[index].constant_mulsub0),
			u8x4(derived_setup.elems[index].constant_mul0),
			u8x4(derived_setup.elems[index].constant_add0),
			u8x4(derived_setup.elems[index].constant_muladd1),
			u8x4(derived_setup.elems[index].constant_mulsub1),
			u8x4(derived_setup.elems[index].constant_mul1),
			u8x4(derived_setup.elems[index].constant_add1),
			u8x4(derived_setup.elems[index].fog_color),
			u8x4(derived_setup.elems[index].blend_color),
			uint(derived_setup.elems[index].fill_color),
			u16(derived_setup.elems[index].dz),
			u8(derived_setup.elems[index].dz_compressed),
			u8(derived_setup.elems[index].min_lod),
			i16x4(derived_setup.elems[index].factors));
#endif
}

#endif
