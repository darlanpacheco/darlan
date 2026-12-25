#ifndef LOAD_TILE_INFO_H_
#define LOAD_TILE_INFO_H_

TileInfo load_tile_info(uint index)
{
#if SMALL_TYPES
	return tile_infos.elems[index];
#else
	return TileInfo(
			tile_infos.elems[index].slo,
			tile_infos.elems[index].shi,
			tile_infos.elems[index].tlo,
			tile_infos.elems[index].thi,
			tile_infos.elems[index].offset,
			tile_infos.elems[index].stride,
			u8(tile_infos.elems[index].fmt),
			u8(tile_infos.elems[index].size),
			u8(tile_infos.elems[index].palette),
			u8(tile_infos.elems[index].mask_s),
			u8(tile_infos.elems[index].shift_s),
			u8(tile_infos.elems[index].mask_t),
			u8(tile_infos.elems[index].shift_t),
			u8(tile_infos.elems[index].flags));
#endif
}

#endif
