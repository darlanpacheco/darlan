
#ifdef X86_PCLMULQDQ_CRC

#define CRC32_FOLD_COPY  crc32_fold_pclmulqdq_copy
#define CRC32_FOLD       crc32_fold_pclmulqdq
#define CRC32_FOLD_RESET crc32_fold_pclmulqdq_reset
#define CRC32_FOLD_FINAL crc32_fold_pclmulqdq_final
#define CRC32            crc32_pclmulqdq

#include "zlib-ng/arch/x86/crc32_pclmulqdq_tpl.h"

#endif
