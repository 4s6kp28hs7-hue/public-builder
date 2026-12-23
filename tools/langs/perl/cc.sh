#!/bin/sh
# the compiler that Configure and make use: clang of wasi-sdk (programs of Configure that run are made for this computer)
for a in "$@"; do [ "$a" = "try.c" ] && try=1; done
W="$SDK/bin/clang --target=wasm32-wasip1 -w -Wno-incompatible-function-pointer-types -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=false"
if [ "$try" ]; then $W try.c -o try.wasm $TRYFLAGS >/dev/null 2>&1 || exit 1; exec cc -w try.c -o try; fi
exec $W "$@"
