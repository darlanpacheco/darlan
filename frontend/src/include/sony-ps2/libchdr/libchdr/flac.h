
#pragma once

#ifndef __FLAC_H__
#define __FLAC_H__

#include <stdint.h>


typedef struct _flac_decoder flac_decoder;
struct _flac_decoder {
	void *                  decoder;
	uint32_t                sample_rate;
	uint8_t                 channels;
	uint8_t                 bits_per_sample;
	uint32_t                compressed_offset;
	const uint8_t *         compressed_start;
	uint32_t                compressed_length;
	const uint8_t *         compressed2_start;
	uint32_t                compressed2_length;
	int16_t *               uncompressed_start[8];
	uint32_t                uncompressed_offset;
	uint32_t                uncompressed_length;
	int                    	uncompressed_swap;
	uint8_t                 custom_header[0x2a];
};


int 		flac_decoder_init(flac_decoder* decoder);
void 		flac_decoder_free(flac_decoder* decoder);
int 		flac_decoder_reset(flac_decoder* decoder, uint32_t sample_rate, uint8_t num_channels, uint32_t block_size, const void *buffer, uint32_t length);
int 		flac_decoder_decode_interleaved(flac_decoder* decoder, int16_t *samples, uint32_t num_samples, int swap_endian);
uint32_t 	flac_decoder_finish(flac_decoder* decoder);

#endif
