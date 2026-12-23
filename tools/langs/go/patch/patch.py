#!/usr/bin/env python3
"""The few lines of Go's runtime that Idle Pro changes (WebAssembly in Safari's engine), written as an overlay of the official
source: python3 patch.py <GOROOT> <folder for the changed files> → overlay.json for `go build -overlay`.
Every change keeps the number of lines, so the export data (and the fingerprint the linker checks) stay the ones of the
official archives, and only runtime.a and time.a have to be replaced."""
import json, os, sys
root, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
os.makedirs(out, exist_ok=True)
over = {}

def change(path, pairs, same_lines=True):
    src = open(f"{root}/src/{path}").read()
    new = src
    for a, b in pairs:
        assert new.count(a) == 1, (path, a, new.count(a))
        new = new.replace(a, b)
    if same_lines:
        assert src.count("\n") == new.count("\n"), path
    p = out + "/" + path.replace("/", "_")
    open(p, "w").write(new)
    over[f"{root}/src/{path}"] = p

# A Go stack lives in the memory of the program, but its calls are also nested in the engine, whose stack is small (1 MB in
# WebKit, about 1200 calls of code that was compiled in a hurry). Go can drop the nested calls and go on from its own
# stack: it does it when a stack grows. Here it does it every 8 KB of stack, so recursion is as deep as in real Go.
change("runtime/stack.go", [(
    "	// Allocate a bigger segment and move the stack.\n",
    "	if stackguard0 != stackForceMove { if n := uintptr(funcMaxSPDelta(findfunc(gp.sched.pc))); gp.sched.sp > gp.stack.lo+stackGuard+n+64 { gp.stackguard0 = gp.stack.lo + stackGuard; if n > 4096 { gp.stackguard0 += 16 }; gogo(&gp.sched) } }\n")])
# (the loop can't have variables, so the work is in a function called with SP as it is)
change("runtime/asm_wasm.s", [("""	loop:
		Loop
			// Get PC_B & PC_F from -8(SP)
""", """	loop:
		Loop
			I32Const $0
			Call runtime·idleguard(SB)
			Drop
			// Get PC_B & PC_F from -8(SP)
"""), ("TEXT wasm_pc_f_loop(SB),NOSPLIT,$0\n", """// The limit of the nested calls: g.stackguard0 = g.stackguard1 = max(g.stack.lo+stackGuard, SP-8192), not for g0; +16 = the next
// function has a big frame, the whole stack is allowed. If a preemption is asked only stackguard1 is written
TEXT runtime·idleguard(SB),NOSPLIT|NOFRAME,$0
	MOVD g_m(g), R1
	Get R1
	I64Eqz
	If
	Else
		MOVD m_g0(R1), R2
		Get R2
		Get g
		I64Ne
		If
			MOVD g_stackguard0(g), R0
			MOVD (g_stack+stack_lo)(g), R1
			Get R1
			I64Const $const_stackGuard
			I64Add
			Set R1
			Get R0
			Get R1
			I64Const $16
			I64Add
			I64Ne
			If
				Get SP
				I64ExtendI32U
				I64Const $8192
				I64Sub
				Set R2
				Get R2
				Get R1
				Get R2
				Get R1
				I64GtS
				Select
				Set R1
			End
			MOVD R1, g_stackguard1(g)
			Get R0
			I64Const $0xffff0000
			I64LtU
			If
				MOVD R1, g_stackguard0(g)
			End
		End
	End
	I32Const $0
	Return

TEXT wasm_pc_f_loop(SB),NOSPLIT,$0
""")], same_lines=False)
# 1 GB of stack for a recursion that never ends would close the app: 64 MB are about a million calls
# After a call that waits Go puts back the limit of the whole stack: it must be the one of the nested calls, kept in
# stackguard1 (which goroutines don't use)
# the garbage collector does the same to the goroutine that started it, while its calls are still nested
change("runtime/preempt.go", [("""			gp.preempt = false
			gp.stackguard0 = gp.stack.lo + stackGuard
""", """			gp.preempt = false
			gp.stackguard0 = gp.stackguard1
""")])
change("runtime/proc.go", [("""we clobbered it in entersyscall/entersyscallblock.
			gp.stackguard0 = gp.stack.lo + stackGuard
""", """we clobbered it in entersyscall/entersyscallblock.
			gp.stackguard0 = gp.stackguard1
"""), ("		maxstacksize = 1000000000\n", "		maxstacksize = 100000000\n")])
json.dump({"Replace": over}, open(out + "/overlay.json", "w"), indent=1)
