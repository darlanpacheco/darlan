

#ifndef STB_INCLUDE_STB_DXT_H
#define STB_INCLUDE_STB_DXT_H

#ifdef __cplusplus
extern "C" {
#endif

#ifdef STB_DXT_STATIC
#define STBDDEF static
#else
#define STBDDEF extern
#endif

#define STB_DXT_NORMAL 0
#define STB_DXT_DITHER 1
#define STB_DXT_HIGHQUAL                                                                           \
    2

STBDDEF void stb_compress_bc1_block(unsigned char* dest,
                                    const unsigned char* src_rgba_four_bytes_per_pixel, int alpha,
                                    int mode);

STBDDEF void stb_compress_bc3_block(unsigned char* dest, const unsigned char* src, int mode);

#define STB_COMPRESS_DXT_BLOCK

#ifdef __cplusplus
}
#endif
#endif
