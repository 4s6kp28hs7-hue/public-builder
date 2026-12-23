#!/bin/sh
# Makes perl.bin: sh build.sh <perl5 v5.42.0> <wasi-sdk 34> [work folder]
# perl5: git clone --depth 1 -b v5.42.0 https://github.com/Perl/perl5. Perl is built twice: for this computer (miniperl runs
# the scripts of the build) and for WebAssembly, with setjmp made with the exceptions of WebAssembly.
# hints.sh and glob.patch come from zeroperl (MIT, © United States Writing Corporation), with changes.
set -e
here=$(cd "$(dirname "$0")" && pwd); src=$(cd "$1" && pwd); SDK=$(cd "$2" && pwd); work=${3:-/tmp/perlb}; export SDK
mkdir -p "$work"; work=$(cd "$work" && pwd); N=$work/native; W=$work/wasm; P=$here
if [ ! -x "$N/perl" ]; then cp -r "$src" "$N"; (cd "$N"; sh ./Configure -des -Dusedevel -Dprefix="$work/np" -Dman1dir=none -Dman3dir=none; make -j"$(nproc)") > "$work/native.log" 2>&1; fi
[ -d "$W" ] || cp -r "$src" "$W"
cd "$W"
sed -e "s|__CC__|$P/cc.sh|g;s|__COMPAT__|$P/compat|g;s|__WASI_SDK_PATH__|$SDK|g;s|__NATIVE_DIR__|$N|g;s|__WASI_SDK_VERSION__|34|g;s|include/wasm32-wasi/|include/wasm32-wasip1/|g" "$P/hints.sh" > hints/wasi.sh
chmod u+w ext/File-Glob/bsd_glob.c ext/POSIX/POSIX.xs
grep -q "I_PWD" ext/File-Glob/bsd_glob.c && patch -p1 < "$P/glob.patch"
sed -i 's|#include <fenv.h>|#include "fenvx.h"|' ext/POSIX/POSIX.xs
sh ./Configure -des -Dusedevel -Dhintfile=wasi > "$work/configure.log" 2>&1
# the tables of the old Asian encodings (4 MB) stay out; what Configure guesses wrong; the archiver of wasi-sdk
rm -rf cpan/Encode/JP cpan/Encode/KR cpan/Encode/CN cpan/Encode/TW cpan/Encode/EBCDIC
for x in CN EBCDIC JP KR TW; do sed -i "s| Encode/$x\b||g" config.sh; done
sed -i "s/d_perl_lc_all_uses_name_value_pairs='define'/d_perl_lc_all_uses_name_value_pairs='undef'/;s/d_perl_lc_all_separator='undef'/d_perl_lc_all_separator='define'/;s/d_perl_lc_all_category_positions_init='undef'/d_perl_lc_all_category_positions_init='define'/" config.sh
sed -i "s|^perl_lc_all_separator=.*|perl_lc_all_separator='\";\"'|;s/^perl_lc_all_category_positions_init=.*/perl_lc_all_category_positions_init='{ 0, 1, 2, 3, 4, 5 }'/" config.sh
sed -i "s|^ar='.*'|ar='$SDK/bin/llvm-ar'|;s|^full_ar='.*'|full_ar='$SDK/bin/llvm-ar'|;s|^ranlib='.*'|ranlib='$SDK/bin/llvm-ranlib'|;s|-I/usr/local/include||g" config.sh
sh ./Configure -S > /dev/null 2>&1
rm -f generate_uudmap; ln -s "$N/generate_uudmap" generate_uudmap
# the link of "perl" fails or has no main: the one that counts is below
make -k -j"$(nproc)" perl > "$work/make.log" 2>&1 || true
CF="-DPERL_CORE -DBIG_TIME -DNO_MATHOMS -fno-strict-aliasing -D_WASI_EMULATED_PROCESS_CLOCKS -D_WASI_EMULATED_GETPID -D_GNU_SOURCE -D_WASI_EMULATED_SIGNAL -I$P/compat -O2 -fwrapv"
"$P/cc.sh" $CF -Dmain=idle_perl -c perlmain.c -o "$work/perlmain.o"
"$P/cc.sh" -O2 -D_WASI_EMULATED_SIGNAL -D_WASI_EMULATED_GETPID -D_GNU_SOURCE -c "$P/idle.c" -o "$work/idle.o"
"$P/cc.sh" -o "$work/perl.wasm" "$work/idle.o" "$work/perlmain.o" $(find lib/auto -name '*.a' | sort -u) DynaLoader.o libperl.a $(cat ext.libs) -lm -lsetjmp \
  -lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-process-clocks -lwasi-emulated-mman -Wl,-z,stack-size=8388608 -Wl,--stack-first -Wl,--strip-all
python3 "$P/lib.py" lib "$work/perl.wasm" "$P/perl.bin"
