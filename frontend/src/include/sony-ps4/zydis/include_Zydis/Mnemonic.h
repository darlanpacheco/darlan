

#ifndef ZYDIS_MNEMONIC_H
#define ZYDIS_MNEMONIC_H

#include <zydis/include_Zydis/Defines.h>
#include <zydis/include_Zydis/ShortString.h>

#ifdef __cplusplus
extern "C" {
#endif


#include <zydis/include_Zydis/Generated/EnumMnemonic.h>



ZYDIS_EXPORT const char* ZydisMnemonicGetString(ZydisMnemonic mnemonic);

ZYDIS_EXPORT const ZydisShortString* ZydisMnemonicGetStringWrapped(ZydisMnemonic mnemonic);



#ifdef __cplusplus
}
#endif

#endif
