
#include <freetype/freetype.h>
#include <freetype/tttags.h>
#include <freetype_internal/ftobjs.h>
#include <freetype_internal/ftstream.h>
#include <freetype_internal_services/svsfnt.h>
#include <freetype_internal_services/svttglyf.h>



  FT_EXPORT_DEF( FT_Bool )
  FT_Face_CheckTrueTypePatents( FT_Face  face )
  {
    FT_UNUSED( face );

    return FALSE;
  }



  FT_EXPORT_DEF( FT_Bool )
  FT_Face_SetUnpatentedHinting( FT_Face  face,
                                FT_Bool  value )
  {
    FT_UNUSED( face );
    FT_UNUSED( value );

    return FALSE;
  }

