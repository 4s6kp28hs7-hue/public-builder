#pragma once
/* What WASI hasn't: included before every file of PHP */
#include <sys/types.h>
#include <sys/socket.h>
#ifndef SO_ERROR
#define SO_ERROR 4
#endif
#ifndef SO_KEEPALIVE
#define SO_KEEPALIVE 9
#endif
#ifndef SO_BROADCAST
#define SO_BROADCAST 6
#endif
#ifndef SO_REUSEADDR
#define SO_REUSEADDR 2
#endif
#ifndef SOL_IP
#define SOL_IP 0
#endif
#ifndef MSG_OOB
#define MSG_OOB 1
#endif
#ifndef PF_UNIX
#define PF_UNIX AF_UNIX
#endif
#ifndef SOMAXCONN
#define SOMAXCONN 128
#endif
#define NI_MAXHOST 255
#define NI_MAXSERV 32
#define NI_NAMEREQD 4
#define NI_NUMERICSERV 2
int getnameinfo(const struct sockaddr *, socklen_t, char *, socklen_t, char *, socklen_t, int);
int socket(int, int, int); int connect(int, const struct sockaddr *, socklen_t); int bind(int, const struct sockaddr *, socklen_t);
int listen(int, int); int getpeername(int, struct sockaddr *, socklen_t *); int getsockname(int, struct sockaddr *, socklen_t *);
int setsockopt(int, int, int, const void *, socklen_t); int gethostname(char *, size_t);
ssize_t sendto(int, const void *, size_t, int, const struct sockaddr *, socklen_t); ssize_t recvfrom(int, void *, size_t, int, struct sockaddr *, socklen_t *);
uid_t getuid(void); gid_t getgid(void); uid_t geteuid(void); gid_t getegid(void); int getgroups(int, gid_t *);
int chown(const char *, uid_t, gid_t); int lchown(const char *, uid_t, gid_t);  mode_t umask(mode_t); int dup(int); int dup2(int, int);
int flock(int, int); int mkstemp(char *); int getdtablesize(void); int kill(pid_t, int);  int fchown(int, uid_t, gid_t); int initgroups(const char *, gid_t);
#define LOCK_SH 1
#define LOCK_EX 2
#define LOCK_NB 4
#define LOCK_UN 8
#include <setjmp.h>
#define sigjmp_buf jmp_buf
#define sigsetjmp(b, m) setjmp(b)
#define siglongjmp(b, v) longjmp(b, v)
pid_t getppid(void);
#define IDLE_CALLS 400
/* there are no permissions: it always works */
#include <sys/stat.h>
#include <unistd.h>
static inline int idle_chmod(const char *p, mode_t m) { (void)m; return access(p, F_OK); }
#define chmod(p, m) idle_chmod(p, m)
