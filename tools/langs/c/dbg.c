#ifdef __cplusplus
extern "C" {
#endif
__attribute__((import_module("idle"), import_name("line"))) void __idle_line(int id, int frame);
__attribute__((import_module("idle"), import_name("enter"))) void __idle_enter(int f, int sp);
__attribute__((import_module("idle"), import_name("leave"))) void __idle_leave(int f);
__attribute__((export_name("__idle_keep"), used)) void __idle_keep(void) { __idle_line(0, 0); __idle_enter(0, 0); __idle_leave(0); }
#ifdef __cplusplus
}
#endif
