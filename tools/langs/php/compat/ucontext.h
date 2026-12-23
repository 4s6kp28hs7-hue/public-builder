#pragma once
/* WASI has no way to switch stacks: Fiber throws an Error (patch.py), this is only for the compiler */
#include <stddef.h>
typedef struct { void *ss_sp; size_t ss_size; int ss_flags; } idle_stack_t;
typedef struct ucontext { struct ucontext *uc_link; idle_stack_t uc_stack; } ucontext_t;
static inline int getcontext(ucontext_t *c) { (void)c; return -1; }
static inline void makecontext(ucontext_t *c, void (*f)(void), int n, ...) { (void)c; (void)f; (void)n; }
static inline int swapcontext(ucontext_t *a, ucontext_t *b) { (void)a; (void)b; return -1; }
