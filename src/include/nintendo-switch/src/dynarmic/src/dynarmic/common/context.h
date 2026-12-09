// SPDX-FileCopyrightText: Copyright 2026 Eden Emulator Project
// SPDX-License-Identifier: GPL-3.0-or-later

#pragma once

#    include <signal.h>
#        include <ucontext.h>
#       include <sys/syscall.h>

#ifdef ARCHITECTURE_arm64
#       define CTX_DECLARE(raw_context) ucontext_t* ucontext = reinterpret_cast<ucontext_t*>(raw_context);  \
        [[maybe_unused]] auto& mctx = ucontext->uc_mcontext; \
        [[maybe_unused]] const auto fpctx = GetFloatingPointState(mctx);
#else
#       define CTX_DECLARE(raw_context) ucontext_t* ucontext = reinterpret_cast<ucontext_t*>(raw_context);  \
        [[maybe_unused]] auto& mctx = ucontext->uc_mcontext;
#endif

// Some OSes define generic helper macros for all architectures

#if defined(ARCHITECTURE_arm64)
#        define CTX_PC (mctx.pc)
#        define CTX_SP (mctx.sp)
#        define CTX_LR (mctx.regs[30])
#        define CTX_PSTATE (mctx.pstate)
#        define CTX_X(i) (mctx.regs[i])
#        define CTX_Q(i) (fpctx->vregs[i])
#        define CTX_FPSR (fpctx->fpsr)
#        define CTX_FPCR (fpctx->fpcr)
#elif defined(ARCHITECTURE_x86_64)
#        define CTX_PC (mctx.gregs[REG_RIP])
#        define CTX_SP (mctx.gregs[REG_RSP])
#elif defined(ARCHITECTURE_riscv64)
#       define CTX_PC (mctx.__gregs[REG_PC])
#       define CTX_SP (mctx.__gregs[REG_SP])
#elif defined(ARCHITECTURE_powerpc64)
// https://github.com/lattera/glibc/blob/master/sysdeps/unix/sysv/linux/powerpc/sys/ucontext.h
#       define CTX_PC (mctx.__regs[REG_PC])
#       define CTX_SP (mctx.__regs[REG_SP])
#elif defined(ARCHITECTURE_mips64)
// https://github.com/lattera/glibc/blob/master/sysdeps/unix/sysv/linux/mips/sys/ucontext.h
#       define CTX_PC (mctx.__pc)
#       define CTX_SP (mctx.__gregs[29])
#elif defined(ARCHITECTURE_loongarch64)
// https://github.com/bminor/glibc/blob/04e750e75b73957cf1c791535a3f4319534a52fc/sysdeps/unix/sysv/linux/loongarch/sys/ucontext.h
#       define CTX_PC (mctx.__pc)
#       define CTX_SP (mctx.__gregs[LARCH_REG_SP])
#elif defined(ARCHITECTURE_sparc64)
// https://github.com/lattera/glibc/blob/master/sysdeps/unix/sysv/linux/mips/sys/ucontext.h
#       define CTX_PC (mctx.__gregs[1]) //%pc
#       define CTX_SP (mctx.__gregs[17]) //%o6
#else
#    error "unimplemented"
#endif

#ifdef ARCHITECTURE_arm64
inline fpsimd_context* GetFloatingPointState(mcontext_t& host_ctx) {
    _aarch64_ctx* header = reinterpret_cast<_aarch64_ctx*>(&host_ctx.__reserved);
    while (header->magic != FPSIMD_MAGIC)
        header = reinterpret_cast<_aarch64_ctx*>(reinterpret_cast<char*>(header) + header->size);
    return reinterpret_cast<fpsimd_context*>(header);
}
#endif
