#define IN(n) __attribute__((import_module("idle"), import_name(#n)))
IN(line) void __idle_line(int id, int frame);
IN(enter) void __idle_enter(int f, int sp);
IN(leave) void __idle_leave(int f);
IN(mark) void __idle_mark(int id);
IN(trace) void __idle_trace(int st, int id);
__attribute__((export_name("__idle_keep"), used)) void __idle_keep(void) { __idle_line(0, 0); __idle_enter(0, 0); __idle_leave(0); __idle_mark(0); __idle_trace(0, 0); }
