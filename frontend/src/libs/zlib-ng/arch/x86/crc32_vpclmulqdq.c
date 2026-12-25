
#ifdef X86_VPCLMULQDQ_CRC

#define X86_VPCLMULQDQ
#define CRC32_FOLD_COPY  crc32_fold_vpclmulqdq_copy
#define CRC32_FOLD       crc32_fold_vpclmulqdq
#define CRC32_FOLD_RESET crc32_fold_vpclmulqdq_reset
#define CRC32_FOLD_FINAL crc32_fold_vpclmulqdq_final
#define CRC32            crc32_vpclmulqdq

#include "zlib-ng/arch/x86/crc32_pclmulqdq_tpl.h"

#endif
