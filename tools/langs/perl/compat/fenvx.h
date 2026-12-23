#include <fenv.h>
#ifndef FE_TOWARDZERO
#define FE_DOWNWARD 0x400
#define FE_UPWARD 0x800
#define FE_TOWARDZERO 0xc00
#endif
#include <signal.h>
#ifndef SIG_SETMASK
#define SIG_BLOCK 0
#define SIG_UNBLOCK 1
#define SIG_SETMASK 2
#define SA_NOCLDSTOP 1
#define SA_SIGINFO 4
#define SA_RESTART 0x10000000
typedef struct { int si_signo, si_errno, si_code, si_pid, si_uid, si_status; void* si_addr; long si_band; } idle_siginfo;
#define siginfo_t idle_siginfo
struct sigaction { union { void (*sa_handler)(int); void (*sa_sigaction)(int, siginfo_t*, void*); }; sigset_t sa_mask; int sa_flags; };
#endif
