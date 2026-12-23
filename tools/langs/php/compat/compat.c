/* The functions of the system that WASI hasn't: they fail, as on a computer without network, users or processes */
#include "idle_wasi.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "netdb.h"
#include "grp.h"
#include "pwd.h"
#define NO(r) { errno = ENOSYS; return r; }
struct hostent *gethostbyname(const char *n) NO(NULL)
struct hostent *gethostbyaddr(const void *a, socklen_t l, int t) NO(NULL)
struct servent *getservbyname(const char *a, const char *b) NO(NULL)
struct servent *getservbyport(int a, const char *b) NO(NULL)
struct protoent *getprotobyname(const char *a) NO(NULL)
struct protoent *getprotobynumber(int a) NO(NULL)
int getaddrinfo(const char *a, const char *b, const struct addrinfo *c, struct addrinfo **d) { return EAI_FAIL; }
void freeaddrinfo(struct addrinfo *a) {}
const char *gai_strerror(int e) { return "there is no network in Idle Pro"; }
int getnameinfo(const struct sockaddr *a, socklen_t b, char *c, socklen_t d, char *e, socklen_t f, int g) { return EAI_FAIL; }
int socket(int a, int b, int c) NO(-1)
int connect(int a, const struct sockaddr *b, socklen_t c) NO(-1)
int bind(int a, const struct sockaddr *b, socklen_t c) NO(-1)
int listen(int a, int b) NO(-1)
int getpeername(int a, struct sockaddr *b, socklen_t *c) NO(-1)
int getsockname(int a, struct sockaddr *b, socklen_t *c) NO(-1)
int setsockopt(int a, int b, int c, const void *d, socklen_t e) NO(-1)
ssize_t sendto(int a, const void *b, size_t c, int d, const struct sockaddr *e, socklen_t f) NO(-1)
ssize_t recvfrom(int a, void *b, size_t c, int d, struct sockaddr *e, socklen_t *f) NO(-1)
int gethostname(char *b, size_t n) { strncpy(b, "ipad", n); return 0; }
static struct passwd me = { "idle", "", 1000, 1000, "", "/", "/bin/sh" };
static struct group us = { "idle", "", 1000, NULL };
struct passwd *getpwnam(const char *n) { return strcmp(n, "idle") ? NULL : &me; }
struct passwd *getpwuid(uid_t u) { return u == 1000 ? &me : NULL; }
struct group *getgrnam(const char *n) { return strcmp(n, "idle") ? NULL : &us; }
struct group *getgrgid(gid_t g) { return g == 1000 ? &us : NULL; }
uid_t getuid(void) { return 1000; }
uid_t geteuid(void) { return 1000; }
gid_t getgid(void) { return 1000; }
gid_t getegid(void) { return 1000; }
int getgroups(int n, gid_t *l) { return 0; }
int initgroups(const char *a, gid_t b) { return 0; }
int chown(const char *p, uid_t u, gid_t g) { return access(p, F_OK); }
int lchown(const char *p, uid_t u, gid_t g) { return access(p, F_OK); }
int fchown(int f, uid_t u, gid_t g) { return 0; }
mode_t umask(mode_t m) { return 022; }
int dup(int f) { return f >= 0 && f < 3 ? f : (errno = ENOSYS, -1); }     /* php://stdin and the others: closing them does nothing */
int dup2(int a, int b) NO(-1)
int flock(int f, int o) { return 0; }                                      /* one program at a time */
int getdtablesize(void) { return 1024; }
int kill(pid_t p, int s) NO(-1)
int mkstemp(char *t) {
  static unsigned n;
  size_t l = strlen(t);
  for (int i = 0; i < 100000; i++) {
    unsigned k = (arc4random() ^ n++) % 2176782336u;
    for (int j = 1; j <= 6; j++) { t[l - j] = "0123456789abcdefghijklmnopqrstuvwxyz"[k % 36]; k /= 36; }
    int f = open(t, O_RDWR | O_CREAT | O_EXCL, 0600);
    if (f >= 0 || errno != EEXIST) return f;
  }
  return -1;
}
FILE *popen(const char *c, const char *m) NO(NULL)
int pclose(FILE *f) NO(-1)
pid_t getppid(void) { return 1; }
void *dlopen(const char *f, int m) NO(NULL)
void *dlsym(void *h, const char *n) NO(NULL)
int dlclose(void *h) NO(-1)
char *dlerror(void) { return "extensions can't be loaded in Idle Pro"; }
pid_t fork(void) NO(-1)
int setuid(uid_t u) NO(-1)
int setgid(gid_t g) NO(-1)
int getpwnam_r(const char *n, struct passwd *p, char *b, size_t l, struct passwd **r) { *r = strcmp(n, "idle") ? NULL : p; if (*r) *p = me; return 0; }
int getpwuid_r(uid_t u, struct passwd *p, char *b, size_t l, struct passwd **r) { *r = u == 1000 ? p : NULL; if (*r) *p = me; return 0; }
char *mktemp(char *t) { int f = mkstemp(t); if (f < 0) *t = 0; else close(f); return t; }
