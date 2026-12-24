// Runs host.js outside the app, with the real Pyodide: node test.mjs <folder with node_modules/pyodide, build/lua.wasm, ruby.wasm>
import fs from 'fs'; import path from 'path'; import vm from 'vm'; import { createRequire } from 'module';
const lab = path.resolve(process.argv[2] || '.'), here = path.dirname(new URL(import.meta.url).pathname);
const { loadPyodide } = createRequire(lab + '/x.js')('pyodide');
const pyodide = await loadPyodide();
let out, answers, cmds, pauses, finish;
const ctx = { console, Intl, TextEncoder, TextDecoder, WebAssembly, Map, Set, URL, performance, crypto, atob, setTimeout, clearTimeout, DecompressionStream, CompressionStream, Response, pyodide,
  post: (k, v) => { if (k === 'done') finish(); else out.push([k, v]); },
  prompt: (t) => {
    if (t.startsWith('@@DBG@@')) { const p = JSON.parse(t.slice(7)); pauses.push(p); return cmds.length ? cmds.shift() : 'continue'; }
    out.push(['ask', t]); return answers.length ? answers.shift() : null; },
  syncFiles: async (files, dir) => {
    const FS = pyodide.FS; pyodide.runPython('import os,shutil;os.chdir("/");shutil.rmtree("/home/pyodide/ws",True);os.makedirs("/home/pyodide/ws")');
    for (const [f, t] of Object.entries(JSON.parse(files))) { FS.mkdirTree(path.dirname('/home/pyodide/ws/' + f)); FS.writeFile('/home/pyodide/ws/' + f, t); }
    FS.mkdirTree('/home/pyodide/ws/' + dir); FS.chdir('/home/pyodide/ws/' + dir); },
  collectFiles: () => {},
  fetch: async (u) => { const n = u.replace('pyapp://localhost/lang/', ''); const f = [here + '/' + n, here + '/java/' + n, here + '/go/' + n, here + '/php/' + n, here + '/perl/' + n, here + '/zig/' + n, lab + '/build/' + n].find(x => fs.existsSync(x)); return f ? new Response(fs.readFileSync(f)) : { ok: false }; } };
// R runs in a frame of the page
ctx.idleRealm = () => { const w = { console, TextDecoder, TextEncoder, performance, crypto, setTimeout, clearTimeout, URL, atob, btoa, Intl, Response, document: { currentScript: null, addEventListener() {}, querySelector() { return null; }, getElementById() { return null; } }, navigator: { userAgent: 'x', language: 'en' }, addEventListener() {}, location: { href: 'http://x/', pathname: '/' } };
  w.window = w; w.self = w; vm.createContext(w); w.eval = s => vm.runInContext(s, w, { filename: 'R.js' }); w.WebAssembly = vm.runInContext('WebAssembly', w); return w; };
ctx.btoa = btoa; ctx.window = ctx; vm.createContext(ctx); vm.runInContext(fs.readFileSync(here + '/host.js', 'utf8'), ctx, { filename: 'host.js' });
export async function run(o, files, dir = '', a = [], c = []) {
  out = []; answers = a; cmds = c; pauses = [];
  const t = performance.now(); const done = new Promise(r => finish = r);
  ctx.runLang(JSON.stringify(files), dir, o); await done;
  return { out, pauses, ms: Math.round(performance.now() - t), read: f => pyodide.FS.readFile('/home/pyodide/ws/' + f, { encoding: 'utf8' }) };
}
export const show = r => { for (const [k, v] of r.out) console.log('  ' + k.padEnd(6) + v); console.log('  (' + r.ms + ' ms)'); };
export const line = p => `${p.file}:${p.line} ${p.func} depth ${p.depth} locals ${JSON.stringify(p.locals.map(v => v[0] + '=' + v[2]))} globals ${JSON.stringify(p.globals.map(v => v[0] + '=' + v[2]))} stack ${JSON.stringify(p.stack)} watch ${JSON.stringify(p.watch)} ${p.eval ? 'eval ' + JSON.stringify(p.eval) : ''}${p.replay ? ' REPLAY' : ''}`;
export async function cpp(b64, files, dir, a = []) {
  out = []; answers = a; cmds = []; pauses = []; const t = performance.now(); const done = new Promise(r => finish = r);
  ctx.runWasm(b64, JSON.stringify(files), dir, 'a.cpp', []); await done; return { out, ms: Math.round(performance.now() - t) };
}
export const zigLab = ctx.zigLab;
