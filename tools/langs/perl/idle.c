// main of perl for Idle Pro. perlmain.c (made by perl's own build) is compiled with -Dmain=idle_perl: its main has three
// arguments, which wasi-libc doesn't know
#define tzset idle_tzset_decl
#define execl idle_execl_decl
#include <unistd.h>
#include <time.h>
#undef tzset
#undef execl
#include <sys/types.h>
extern char** environ;
int idle_perl(int argc, char** argv, char** env);
char* getenv(const char*);
int main(int argc, char** argv) { char* d = getenv("IDLE_DIR"); if (d) chdir(d); return idle_perl(argc, argv, environ); }

// what WASI doesn't have: users, processes
int getuid(void) { return 501; } int geteuid(void) { return 501; } int getgid(void) { return 20; } int getegid(void) { return 20; }
int setuid(uid_t u) { return -1; } int setgid(gid_t g) { return -1; }
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <signal.h>
#define NO(sig) { errno = ENOSYS; return -1; }
int do_aspawn(int a, int b, int c) NO() int do_spawn(int a) NO()
int execl(const char* a, const char* b, const char* c, const char* d, const char* e) NO() int execv(const char* p, char* const a[]) NO() int execvp(const char* p, char* const a[]) NO()
int wait(int* s) { errno = ECHILD; return -1; }
int pause(void) NO() int mknod(const char* p, unsigned m, unsigned d) NO()
mode_t umask(mode_t m) { static mode_t now = 022; mode_t old = now; now = m; return old; }
char* ttyname(int fd) { return 0; }
int kill(int pid, int sig) { if (pid == getpid() || pid == 0) return sig ? raise(sig) : 0; errno = ESRCH; return -1; }
int sigemptyset(sigset_t* s) { *s = 0; return 0; } int sigfillset(sigset_t* s) { *s = 255; return 0; }
int sigaddset(sigset_t* s, int n) { return 0; } int sigdelset(sigset_t* s, int n) { return 0; } int sigismember(const sigset_t* s, int n) { return 0; }
int sigprocmask(int h, const sigset_t* s, sigset_t* o) { if (o) *o = 0; return 0; } int sigpending(sigset_t* s) { *s = 0; return 0; }
int sigsuspend(const sigset_t* s) NO()
struct sigaction { void (*handler)(int); sigset_t mask; int flags; };
int sigaction(int n, const struct sigaction* a, struct sigaction* o) {
  void (*old)(int) = a ? signal(n, a->handler) : SIG_DFL;
  if (old == SIG_ERR) return -1;
  if (o) { memset(o, 0, sizeof *o); o->handler = old; }
  return 0;
}

// The local time (wasi-libc only has UTC). IDLE_TZ: "offset;when:offset;when:offset…" in seconds, IDLE_TZN: "CET,CEST"
static long long whens[400]; static int offs[400], count = -1; static char names[2][16] = { "UTC", "UTC" };
extern char* tzname[];         // of POSIX.xs
int tzset(void) {
  const char* s = getenv("IDLE_TZ"), *n = getenv("IDLE_TZN");
  if (count >= 0) return 0;
  count = 1; whens[0] = -(1LL << 60); offs[0] = s ? atoi(s) : 0;
  while (s && (s = strchr(s, ';')) && count < 400) { char* e; whens[count] = strtoll(++s, &e, 10); if (*e != ':') break; offs[count++] = atoi(e + 1); s = e; }
  if (n) { const char* c = strchr(n, ','); size_t k = c ? (size_t)(c - n) : strlen(n); if (k > 15) k = 15; memcpy(names[0], n, k); names[0][k] = 0; strncpy(names[1], c ? c + 1 : names[0], 15); }
  tzname[0] = names[0]; tzname[1] = names[1];
  return 0;
}
static int offset(long long t) { tzset(); int i = count - 1; while (i > 0 && whens[i] > t) i--; return offs[i]; }
static int summer(long long t) { int o = offset(t), a = offset(t - 182 * 86400LL), b = offset(t + 182 * 86400LL); return o > a || o > b; }
struct tm* localtime_r(const time_t* t, struct tm* r) {
  time_t x = *t + offset(*t);
  if (!gmtime_r(&x, r)) return 0;
  r->tm_isdst = summer(*t); r->tm_gmtoff = offset(*t); r->tm_zone = names[r->tm_isdst];
  return r;
}
struct tm* localtime(const time_t* t) { static struct tm r; return localtime_r(t, &r); }
time_t mktime(struct tm* r) {
  time_t g = timegm(r), t = g - offset(g);
  t = g - offset(t);
  localtime_r(&t, r);
  return t;
}

// Two numbers for the same file (open STDOUT, ">&", $x; Test::More): WASI has no dup, host.js does it
__attribute__((import_module("idle"), import_name("dup"))) int idle_host_dup(int from, int to);
static int again(int a, int b) { int r = idle_host_dup(a, b); if (r < 0) { errno = EBADF; return -1; } return r; }
int dup(int a) { return again(a, -1); }
int dup2(int a, int b) { return a == b ? b : again(a, b); }
int dup3(int a, int b, int flags) { return dup2(a, b); }
