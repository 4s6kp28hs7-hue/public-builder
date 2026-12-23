#include "textflag.h"

// func where() (gp, off uintptr): the goroutine, and how deep in its stack the caller is (it doesn't change when the stack moves)
TEXT ·where(SB), NOSPLIT, $0-16
	MOVD g, gp+0(FP)
	MOVD 8(g), R0
	Get R0
	Get SP
	I64ExtendI32U
	I64Sub
	Set R0
	MOVD R0, off+8(FP)
	RET
