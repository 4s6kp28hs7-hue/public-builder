// Lua 5.4 as a WASI program: CLANG=<@yowasp/clang folder> LUA=<lua sources> EH=<ClangEH unpacked> node build-lua.mjs
// (compiled as C++, so Lua's errors are WebAssembly exceptions like the ones of the C++ programs)
const {runClang} = await import(process.env.CLANG + '/gen/bundle.js');
import fs from 'fs'; import path from 'path';
const tree=d=>Object.fromEntries(fs.readdirSync(d,{withFileTypes:true}).map(e=>[e.name,e.isDirectory()?tree(path.join(d,e.name)):new Uint8Array(fs.readFileSync(path.join(d,e.name)))]));
const src=process.env.LUA;
const files={__idle_eh:tree(process.env.EH + '/__idle_eh')};
for(const f of fs.readdirSync(src)) if(/\.[ch]$/.test(f)&&f!='onelua.c'&&!f.startsWith('ltests')) files[f]=fs.readFileSync(src+'/'+f,'utf8').replace(/#include "ltests.h"/,'');
// WASI has no processes and no temporary files of its own
files['idle_stubs.h']=`#pragma once
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define l_system(c) idle_system(c)
static inline int idle_system(const char*c){(void)c;return -1;}
#define system idle_system
static inline FILE*idle_tmpfile(void){static int n;char b[32];snprintf(b,sizeof b,"/.idle/tmp%d",n++);return fopen(b,"w+b");}
#define tmpfile idle_tmpfile
#define LUA_TMPNAMBUFSIZE 32
#define lua_tmpnam(b,e) {static int k;snprintf(b,32,"/.idle/lua_%06d",k++);e=0;}
#define LUA_USE_IDLE 1
`;
const cs=Object.keys(files).filter(f=>/\.c$/.test(f)&&f!='luac.c');
let diag='';const dec=new TextDecoder();const sink=b=>{if(b)diag+=dec.decode(b,{stream:true})};
const args=['clang++','-x','c++','-O2','-DNDEBUG','-include','idle_stubs.h','-D_WASI_EMULATED_SIGNAL','-D_WASI_EMULATED_PROCESS_CLOCKS','-DLUA_COMPAT_5_3','-Wno-deprecated',
 '-fwasm-exceptions','-mllvm','-wasm-use-legacy-eh=false','-nostdinc++','-isystem','__idle_eh/site',...cs,'-x','none','-L__idle_eh/lib','-lunwind','-lwasi-emulated-signal','-lwasi-emulated-process-clocks','-Wl,-z,stack-size=1048576','-o','lua.wasm'];
try{const o=await runClang(args,files,{stdout:sink,stderr:sink});fs.writeFileSync('lua.wasm',o['lua.wasm']);console.log('ok',o['lua.wasm'].length)}catch(e){console.log('fail',e.message)}
console.log(diag.split('\n').filter(l=>/error/.test(l)).slice(0,20).join('\n'));
