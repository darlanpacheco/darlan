#define STB_IMAGE_STATIC
#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_GIF
#define STBI_NO_STDIO
#include "plutovg-stb-image.h"

unsigned char *gif_decode(const unsigned char *data, int length, int **delays, int *width, int *height, int *frames) {
	int channels = 0;
	return stbi_load_gif_from_memory(data, length, delays, width, height, frames, &channels, 4);
}
