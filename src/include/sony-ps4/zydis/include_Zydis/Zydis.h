

#ifndef ZYDIS_H
#define ZYDIS_H

#include <zydis/dependencies_zycore_include_Zycore/Defines.h>
#include <zydis/dependencies_zycore_include_Zycore/Types.h>

#if !defined(ZYDIS_DISABLE_DECODER)
#   include <zydis/include_Zydis/Decoder.h>
#   include <zydis/include_Zydis/DecoderTypes.h>
#endif

#if !defined(ZYDIS_DISABLE_ENCODER)
#   include <zydis/include_Zydis/Encoder.h>
#endif

#if !defined(ZYDIS_DISABLE_FORMATTER)
#   include <zydis/include_Zydis/Formatter.h>
#endif

#if !defined(ZYDIS_DISABLE_SEGMENT)
#   include <zydis/include_Zydis/Segment.h>
#endif

#if !defined(ZYDIS_DISABLE_DECODER) && !defined(ZYDIS_DISABLE_FORMATTER)
#   include <zydis/include_Zydis/Disassembler.h>
#endif

#include <zydis/include_Zydis/MetaInfo.h>
#include <zydis/include_Zydis/Mnemonic.h>
#include <zydis/include_Zydis/Register.h>
#include <zydis/include_Zydis/SharedTypes.h>
#include <zydis/include_Zydis/Status.h>
#include <zydis/include_Zydis/Utils.h>

#ifdef __cplusplus
extern "C" {
#endif




#define ZYDIS_VERSION (ZyanU64)0x0004000000000000


#define ZYDIS_VERSION_MAJOR(version) (ZyanU16)(((version) & 0xFFFF000000000000) >> 48)

#define ZYDIS_VERSION_MINOR(version) (ZyanU16)(((version) & 0x0000FFFF00000000) >> 32)

#define ZYDIS_VERSION_PATCH(version) (ZyanU16)(((version) & 0x00000000FFFF0000) >> 16)

#define ZYDIS_VERSION_BUILD(version) (ZyanU16)((version) & 0x000000000000FFFF)



typedef enum ZydisFeature_
{
    ZYDIS_FEATURE_DECODER,
    ZYDIS_FEATURE_ENCODER,
    ZYDIS_FEATURE_FORMATTER,
    ZYDIS_FEATURE_AVX512,
    ZYDIS_FEATURE_KNC,
    ZYDIS_FEATURE_SEGMENT,

    ZYDIS_FEATURE_MAX_VALUE = ZYDIS_FEATURE_SEGMENT,
    ZYDIS_FEATURE_REQUIRED_BITS = ZYAN_BITS_TO_REPRESENT(ZYDIS_FEATURE_MAX_VALUE)
} ZydisFeature;


ZYDIS_EXPORT ZyanU64 ZydisGetVersion(void);

ZYDIS_EXPORT ZyanStatus ZydisIsFeatureEnabled(ZydisFeature feature);



#ifdef __cplusplus
}
#endif

#endif
