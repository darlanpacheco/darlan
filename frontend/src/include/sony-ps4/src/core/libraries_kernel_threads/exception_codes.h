
#pragma once

#include "common/types.h"

constexpr s32 POSIX_SS_ONSTACK = 0x0001;
constexpr s32 POSIX_SS_DISABLE = 0x0004;

constexpr s32 POSIX_SIGHUP = 1;
constexpr s32 POSIX_SIGINT = 2;
constexpr s32 POSIX_SIGQUIT = 3;
constexpr s32 POSIX_SIGILL = 4;
constexpr s32 POSIX_SIGTRAP = 5;
constexpr s32 POSIX_SIGABRT = 6;
constexpr s32 POSIX_SIGEMT = 7;
constexpr s32 POSIX_SIGFPE = 8;
constexpr s32 POSIX_SIGKILL = 9;
constexpr s32 POSIX_SIGBUS = 10;
constexpr s32 POSIX_SIGSEGV = 11;
constexpr s32 POSIX_SIGSYS = 12;
constexpr s32 POSIX_SIGPIPE = 13;
constexpr s32 POSIX_SIGALRM = 14;
constexpr s32 POSIX_SIGTERM = 15;
constexpr s32 POSIX_SIGURG = 16;
constexpr s32 POSIX_SIGSTOP = 17;
constexpr s32 POSIX_SIGTSTP = 18;
constexpr s32 POSIX_SIGCONT = 19;
constexpr s32 POSIX_SIGCHLD = 20;
constexpr s32 POSIX_SIGTTIN = 21;
constexpr s32 POSIX_SIGTTOU = 22;
constexpr s32 POSIX_SIGIO = 23;
constexpr s32 POSIX_SIGXCPU = 24;
constexpr s32 POSIX_SIGXFSZ = 25;
constexpr s32 POSIX_SIGVTALRM = 26;
constexpr s32 POSIX_SIGPROF = 27;
constexpr s32 POSIX_SIGWINCH = 28;
constexpr s32 POSIX_SIGINFO = 29;
constexpr s32 POSIX_SIGUSR1 = 30;
constexpr s32 POSIX_SIGUSR2 = 31;
constexpr s32 POSIX_SIGTHR = 32;
constexpr s32 POSIX_SIGLIBRT = 33;

constexpr s32 POSIX_SA_ONSTACK = 0x0001;
constexpr s32 POSIX_SA_RESTART = 0x0002;
constexpr s32 POSIX_SA_RESETHAND = 0x0004;
constexpr s32 POSIX_SA_NODEFER = 0x0010;
constexpr s32 POSIX_SA_NOCLDWAIT = 0x0020;
constexpr s32 POSIX_SA_SIGINFO = 0x0040;

constexpr s32 POSIX_SIG_BLOCK = 1;
constexpr s32 POSIX_SIG_UNBLOCK = 2;
constexpr s32 POSIX_SIG_SETMASK = 3;

constexpr VAddr POSIX_SIG_DFL = 0;
constexpr VAddr POSIX_SIG_IGN = 1;

constexpr s32 POSIX_ILL_ILLOPC = 1;
constexpr s32 POSIX_ILL_ILLOPN = 2;
constexpr s32 POSIX_ILL_ILLADR = 3;
constexpr s32 POSIX_ILL_ILLTRP = 4;
constexpr s32 POSIX_ILL_PRVOPC = 5;
constexpr s32 POSIX_ILL_PRVREG = 6;
constexpr s32 POSIX_ILL_COPROC = 7;
constexpr s32 POSIX_ILL_BADSTK = 8;

constexpr s32 POSIX_BUS_ADRALN = 1;
constexpr s32 POSIX_BUS_ADRERR = 2;
constexpr s32 POSIX_BUS_OBJERR = 3;

constexpr s32 POSIX_SEGV_MAPERR = 1;
constexpr s32 POSIX_SEGV_ACCERR = 2;

constexpr s32 POSIX_FPE_INTOVF = 1;
constexpr s32 POSIX_FPE_INTDIV = 2;
constexpr s32 POSIX_FPE_FLTDIV = 3;
constexpr s32 POSIX_FPE_FLTOVF = 4;
constexpr s32 POSIX_FPE_FLTUND = 5;
constexpr s32 POSIX_FPE_FLTRES = 6;
constexpr s32 POSIX_FPE_FLTINV = 7;
constexpr s32 POSIX_FPE_FLTSUB = 8;

constexpr s32 POSIX_TRAP_BRKPT = 1;
constexpr s32 POSIX_TRAP_TRACE = 2;
constexpr s32 POSIX_TRAP_DTRACE = 3;

constexpr s32 POSIX_CLD_EXITED = 1;
constexpr s32 POSIX_CLD_KILLED =
    2;
constexpr s32 POSIX_CLD_DUMPED = 3;
constexpr s32 POSIX_CLD_TRAPPED = 4;
constexpr s32 POSIX_CLD_STOPPED = 5;
constexpr s32 POSIX_CLD_CONTINUED = 6;

constexpr s32 POSIX_POLL_IN = 1;
constexpr s32 POSIX_POLL_OUT = 2;
constexpr s32 POSIX_POLL_MSG = 3;
constexpr s32 POSIX_POLL_ERR = 4;
constexpr s32 POSIX_POLL_PRI = 5;
constexpr s32 POSIX_POLL_HUP = 6;

constexpr s32 POSIX_SI_NOINFO = 0;
constexpr s32 POSIX_SI_LWP = 0x10007;