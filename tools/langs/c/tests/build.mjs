// clang like in the app (CRuntime.swift), in Node: build(<folder of @yowasp/clang>, <__idle_eh unpacked>, files, sources, flags) → wasm
import fs from 'fs';
let mod = null, eh = null;
const tree = d => Object.fromEntries(fs.readdirSync(d, { withFileTypes: true }).map(e => [e.name, e.isDirectory() ? tree(d + '/' + e.name) : new Uint8Array(fs.readFileSync(d + '/' + e.name))]));
export async function build(pack, ehDir, files, sources, flags, debug = true) {
  mod ??= await import(pack + '/gen/bundle.js'); eh ??= tree(ehDir);
  const cpp = sources.some(s => /\.(cc|cpp|cxx)$/.test(s)), root = {};
  for (const [p, t] of Object.entries(files)) { const l = p.split('/'); let d = root; for (const x of l.slice(0, -1)) d = d[x] ??= {}; d[l.at(-1)] = t; }
  let args = [cpp ? 'clang++' : 'clang', ...(flags || [cpp ? '-std=c++20' : '-std=c17', '-O1', '-Wall'])];
  if (debug) { args = args.filter(a => !/^-(O|g)/.test(a)); args.push('-O0', '-gdwarf-4', '-fstandalone-debug'); root[cpp ? '__idle_dbg.cpp' : '__idle_dbg.c'] = fs.readFileSync(new URL('../dbg.c', import.meta.url), 'utf8'); }
  if (cpp) { args.push('-fwasm-exceptions', '-mllvm', '-wasm-use-legacy-eh=false', '-nostdinc++', '-isystem', '__idle_eh/site'); root.__idle_eh = eh; }
  if (Object.values(files).some(t => /bits\/stdc\+\+\.h/.test(t))) { root.__idle_inc = { bits: { 'stdc++.h': fs.readFileSync(new URL('../stdc++.h', import.meta.url), 'utf8') } }; args.push('-isystem', '__idle_inc'); }
  args.push(...sources);
  if (debug) args.push(cpp ? '__idle_dbg.cpp' : '__idle_dbg.c');
  if (cpp) args.push('-L__idle_eh/lib', '-lunwind', '__idle_eh/lib/idle_catch.o', '-Wl,--wrap=__main_void');
  args.push('-Wl,--export=fflush', '-o', 'p.wasm');
  let diag = ''; const dec = new TextDecoder(), sink = b => { if (b) diag += dec.decode(b, { stream: true }); };
  try { const o = await mod.runClang(args, root, { stdout: sink, stderr: sink }); return { wasm: o['p.wasm'], diag }; } catch (e) { return { diag: diag || String(e) }; }
}
