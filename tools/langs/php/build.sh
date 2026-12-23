#!/bin/sh
# Makes php.wasm.gz: sh build.sh <php-src 8.5> <wasi-sdk 34> <folder with sqlite3.c and sqlite3.h> [work folder]
# php-src: git clone --depth 1 -b php-8.5.14 https://github.com/php/php-src (needs re2c, bison, autoconf, php and
# build/PHP-Parser-5.6.1 = git clone -b v5.6.1 https://github.com/nikic/PHP-Parser, for the *_arginfo.h file).
# Left out because they are LGPL: mbstring (mb.c has our own mb_ functions) and bcmath.
set -e
here=$(cd "$(dirname "$0")" && pwd); src=$(cd "$1" && pwd); sdk=$(cd "$2" && pwd); sq=$(cd "$3" && pwd); work=${4:-/tmp/phpb}
mkdir -p "$work"; work=$(cd "$work" && pwd)
python3 "$here/patch.py" "$src"
[ -f "$src/configure" ] || (cd "$src" && ./buildconf --force)
export CC="$sdk/bin/clang --target=wasm32-wasip1" CXX="$sdk/bin/clang++ --target=wasm32-wasip1" AR="$sdk/bin/llvm-ar" RANLIB="$sdk/bin/llvm-ranlib" NM="$sdk/bin/llvm-nm"
# integers of 64 bits, as on every computer (PHP does the same on x32, which has pointers of 32 bits too)
W="-DZEND_ENABLE_ZVAL_LONG64=1 -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_WASI_EMULATED_PROCESS_CLOCKS -D_WASI_EMULATED_MMAN"
export CPPFLAGS="-I$here/compat -include $here/compat/idle_wasi.h"
export CFLAGS="$CPPFLAGS -O2 $W -mllvm -wasm-enable-sjlj -mllvm -wasm-use-legacy-eh=false -Wno-implicit-function-declaration -Wno-int-conversion"
export LDFLAGS="-lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-process-clocks -lwasi-emulated-mman -lsetjmp"
export SQLITE_CFLAGS="-I$sq" SQLITE_LIBS="-L$work -lsqlite3"
if [ ! -f "$work/libsqlite3.a" ]; then
  $CC -O2 $W -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_OMIT_WAL -DSQLITE_ENABLE_COLUMN_METADATA -DSQLITE_ENABLE_FTS5 -DSQLITE_ENABLE_MATH_FUNCTIONS -DSQLITE_DEFAULT_MEMSTATUS=0 -DSQLITE_TEMP_STORE=3 -c "$sq/sqlite3.c" -o "$work/sqlite3.o"
  $AR rcs "$work/libsqlite3.a" "$work/sqlite3.o"
fi
cd "$work"
if [ ! -f Makefile ]; then
  "$src/configure" --host=wasm32-wasi --build=x86_64-linux-gnu --disable-all --disable-cli --disable-cgi --disable-phpdbg --enable-embed=static \
    --disable-fiber-asm --disable-zend-signals --without-pcre-jit --disable-opcache-jit --enable-ctype --enable-filter --enable-tokenizer --enable-calendar \
    --enable-session --enable-pdo --with-pdo-sqlite --with-sqlite3 --with-iconv --without-valgrind --disable-gcc-global-regs --disable-rpath > configure.log
  sed -i -E 's/^#define (HAVE_GETRUSAGE|HAVE_IF_NAMETOINDEX|HAVE_MMAP) 1/\/* no \1 *\//' main/php_config.h
fi
make -j"$(nproc)" libphp.la > make.log 2>&1 || { grep error: make.log; exit 1; }
cp "$here/idle.stub.php" .
php "$src/build/gen_stub.php" -f idle.stub.php
I="-I. -I$src -I$src/main -I$src/Zend -I$src/TSRM -Imain -IZend"
for f in "$here/idle.c" "$here/mb.c" "$here/compat/compat.c"; do $CC $CFLAGS $I -c "$f" -o "idle_$(basename "$f" .c).o"; done
$CC $CFLAGS -o php.wasm idle_idle.o idle_mb.o idle_compat.o libs/libphp.a $SQLITE_LIBS $LDFLAGS -lm -Wl,-z,stack-size=4194304 -Wl,--stack-first -Wl,--strip-all,--error-limit=0
gzip -9 -n -c php.wasm > "$here/php.wasm.gz"
ls -l php.wasm "$here/php.wasm.gz"
