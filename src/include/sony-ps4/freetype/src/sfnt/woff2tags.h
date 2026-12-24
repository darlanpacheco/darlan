

#ifndef WOFF2TAGS_H
#define WOFF2TAGS_H


#include <freetype_internal/ftobjs.h>
#include <freetype_internal/compiler-macros.h>


FT_BEGIN_HEADER

#ifdef FT_CONFIG_OPTION_USE_BROTLI

  FT_LOCAL( FT_Tag )
  woff2_known_tags( FT_Byte  index );

#endif

FT_END_HEADER

#endif


