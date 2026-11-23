#ifndef Z_ENCODE_H_
#define Z_ENCODE_H_

int z_decompress(u16 z_)
{
	int z = int(z_);
	int exponent = z >> 11;
	int mantissa = z & 0x7ff;
	int shift = max(6 - exponent, 0);
	int base = 0x40000 - (0x40000 >> exponent);
	return (mantissa << shift) + base;
}

u16 z_compress(int z)
{
	int inv_z = max(0x3ffff - z, 1);
	int exponent = 17 - findMSB(inv_z);
	exponent = clamp(exponent, 0, 7);
	int shift = max(6 - exponent, 0);
	int mantissa = (z >> shift) & 0x7ff;
	return u16((exponent << 11) + mantissa);
}

int dz_decompress(int dz)
{
	return 1 << dz;
}

int dz_compress(int dz)
{
	return max(findMSB(dz), 0);
}

#endif
