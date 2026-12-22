



#pragma once

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

#include "common/FileSystem.h"

#define WINSIZE 32768U
#define CHUNK (64 * 1024)

#ifdef _WIN32
#pragma pack(push, indexData, 1)
#endif

struct point
{
	s64 out;
	s64 in;
	int bits;
	unsigned char window[WINSIZE];
}
#ifndef _WIN32
__attribute__((packed))
#endif
;

typedef struct point Point;

struct access
{
	int have;
	int size;
	struct point* list;

	s32 span;
	s64 uncompressed_size;
}
#ifndef _WIN32
__attribute__((packed))
#endif
;

typedef struct access Access;

#ifdef _WIN32
#pragma pack(pop, indexData)
#endif

static inline void free_index(struct access* index)
{
	if (index != NULL)
	{
		free(index->list);
		free(index);
	}
}

static inline struct access* addpoint(struct access* index, int bits,
							  s64 in, s64 out, unsigned left, unsigned char* window)
{
	struct point* next;

	if (index == NULL)
	{
		index = (Access*)malloc(sizeof(struct access));
		if (index == NULL)
			return NULL;
		index->list = (Point*)malloc(sizeof(struct point) << 3);
		if (index->list == NULL)
		{
			free(index);
			return NULL;
		}
		index->size = 8;
		index->have = 0;
	}

	else if (index->have == index->size)
	{
		index->size <<= 1;
		next = (Point*)realloc(index->list, sizeof(struct point) * index->size);
		if (next == NULL)
		{
			free_index(index);
			return NULL;
		}
		index->list = next;
	}

	next = index->list + index->have;
	next->bits = bits;
	next->in = in;
	next->out = out;
	if (left)
		memcpy(next->window, window + WINSIZE - left, left);
	if (left < WINSIZE)
		memcpy(next->window + left, window, WINSIZE - left);
	index->have++;

	return index;
}

static inline int build_index(FILE* in, s64 span, struct access** built)
{
	int ret;
	s64 totin, totout, totPrinted;
	s64 last;
	struct access* index;
	z_stream strm;
	unsigned char input[CHUNK];
	unsigned char window[WINSIZE];

	strm.zalloc = Z_NULL;
	strm.zfree = Z_NULL;
	strm.opaque = Z_NULL;
	strm.avail_in = 0;
	strm.next_in = Z_NULL;
	ret = inflateInit2(&strm, 47);
	if (ret != Z_OK)
		return ret;

	totin = totout = last = totPrinted = 0;
	index = NULL;
	strm.avail_out = 0;
	do
	{
		strm.avail_in = fread(input, 1, CHUNK, in);
		if (ferror(in))
		{
			ret = Z_ERRNO;
			goto build_index_error;
		}
		if (strm.avail_in == 0)
		{
			ret = Z_DATA_ERROR;
			goto build_index_error;
		}
		strm.next_in = input;

		do
		{
			if (strm.avail_out == 0)
			{
				strm.avail_out = WINSIZE;
				strm.next_out = window;
			}

			totin += strm.avail_in;
			totout += strm.avail_out;
			ret = inflate(&strm, Z_BLOCK);
			totin -= strm.avail_in;
			totout -= strm.avail_out;
			if (ret == Z_NEED_DICT)
				ret = Z_DATA_ERROR;
			if (ret == Z_MEM_ERROR || ret == Z_DATA_ERROR)
				goto build_index_error;
			if (ret == Z_STREAM_END)
				break;

			if ((strm.data_type & 128) && !(strm.data_type & 64) &&
				(totout == 0 || totout - last > span))
			{
				index = addpoint(index, strm.data_type & 7, totin,
								 totout, strm.avail_out, window);
				if (index == NULL)
				{
					ret = Z_MEM_ERROR;
					goto build_index_error;
				}
				last = totout;
			}
		} while (strm.avail_in != 0);
		if (totin / (50 * 1024 * 1024) != totPrinted / (50 * 1024 * 1024))
		{
			printf("%dMB ", (int)(totin / (1024 * 1024)));
			totPrinted = totin;
		}
	} while (ret != Z_STREAM_END);

	if (index == NULL)
	{
		return 0;
	}

	(void)inflateEnd(&strm);
	index->list = (Point*)realloc(index->list, sizeof(struct point) * index->have);
	index->size = index->have;
	index->span = span;
	index->uncompressed_size = totout;
	*built = index;
	return index->have;

build_index_error:
	(void)inflateEnd(&strm);
	if (index != NULL)
		free_index(index);
	return ret;
}

typedef struct zstate
{
	s64 out_offset;
	s64 in_offset;
	z_stream strm;
	int isValid;
} Zstate;

static inline s64 getInOffset(zstate* state)
{
	return state->in_offset;
}

static inline int extract(FILE* in, struct access* index, s64 offset,
				  unsigned char* buf, int len, zstate* state)
{
	int ret, skip;
	struct point* here;
	unsigned char input[CHUNK];
	unsigned char discard[WINSIZE];
	int isEnd = 0;

	if (len < 0 || state == nullptr)
		return 0;

	if (state->isValid && offset != state->out_offset)
	{
		inflateEnd(&state->strm);
		state->isValid = 0;
	}
	state->out_offset = offset;

	if (state->isValid)
	{
		state->isValid = 0;
		FileSystem::FSeek64(in, state->in_offset, SEEK_SET);
		state->strm.avail_in = 0;
		offset = 0;
		skip = 1;
	}
	else
	{
		here = index->list;
		ret = index->have;
		while (--ret && here[1].out <= offset)
			here++;

		state->strm.zalloc = Z_NULL;
		state->strm.zfree = Z_NULL;
		state->strm.opaque = Z_NULL;
		state->strm.avail_in = 0;
		state->strm.next_in = Z_NULL;
		ret = inflateInit2(&state->strm, -15);
		if (ret != Z_OK)
			return ret;
		ret = FileSystem::FSeek64(in, here->in - (here->bits ? 1 : 0), SEEK_SET);
		if (ret == -1)
			goto extract_ret;
		if (here->bits)
		{
			ret = getc(in);
			if (ret == -1)
			{
				ret = ferror(in) ? Z_ERRNO : Z_DATA_ERROR;
				goto extract_ret;
			}
			inflatePrime(&state->strm, here->bits, ret >> (8 - here->bits));
		}
		inflateSetDictionary(&state->strm, here->window, WINSIZE);

		offset -= here->out;
		state->strm.avail_in = 0;
		skip = 1;
	}

	do
	{
		if (offset == 0 && skip)
		{
			state->strm.avail_out = len;
			state->strm.next_out = buf;
			skip = 0;
		}
		if (offset > WINSIZE)
		{
			state->strm.avail_out = WINSIZE;
			state->strm.next_out = discard;
			offset -= WINSIZE;
		}
		else if (offset != 0)
		{
			state->strm.avail_out = (unsigned)offset;
			state->strm.next_out = discard;
			offset = 0;
		}

		do
		{
			if (state->strm.avail_in == 0)
			{
				state->in_offset = FileSystem::FTell64(in);
				state->strm.avail_in = fread(input, 1, CHUNK, in);
				if (ferror(in))
				{
					ret = Z_ERRNO;
					goto extract_ret;
				}
				if (state->strm.avail_in == 0)
				{
					ret = Z_DATA_ERROR;
					goto extract_ret;
				}
				state->strm.next_in = input;
			}
			uint prev_in = state->strm.avail_in;
			ret = inflate(&state->strm, Z_NO_FLUSH);
			state->in_offset += (prev_in - state->strm.avail_in);
			if (ret == Z_NEED_DICT)
				ret = Z_DATA_ERROR;
			if (ret == Z_MEM_ERROR || ret == Z_DATA_ERROR)
				goto extract_ret;
			if (ret == Z_STREAM_END)
				break;
		} while (state->strm.avail_out != 0);

		if (ret == Z_STREAM_END)
			break;

	} while (skip);

	isEnd = ret == Z_STREAM_END;
	ret = skip ? 0 : len - state->strm.avail_out;

extract_ret:
	if (ret == len && !isEnd)
	{
		state->out_offset += len;
		state->isValid = 1;
	}
	else
		inflateEnd(&state->strm);

	return ret;
}
