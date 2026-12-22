#pragma once

typedef struct {
	const unsigned char * Buffer;
	int Position;
	int LengthBits;
} BitReaderCxt;


void InitBitReaderCxt(BitReaderCxt* br, const void * buffer, int bufferSize);
int PeekInt(BitReaderCxt* br, const int bits);
int ReadInt(BitReaderCxt* br, const int bits);
int ReadSignedInt(BitReaderCxt* br, const int bits);
int ReadOffsetBinary(BitReaderCxt* br, const int bits);
void AlignPosition(BitReaderCxt* br, const unsigned int multiple);
