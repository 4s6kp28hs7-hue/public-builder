// The official tests of JavaScript (test262), run as they are and then with the calls of the debugger:
//   node j2.mjs <test262> <typescript.js> [pattern]
import fs from 'fs'; import path from 'path'; import vm from 'vm'; import { createRequire } from 'module';
const [, , T, tsfile, pat] = process.argv, here = path.dirname(new URL(import.meta.url).pathname);
const ts = createRequire(import.meta.url)(path.resolve(tsfile));
const src = fs.readFileSync(here + '/../../js.part.js', 'utf8'), head = fs.readFileSync(here + '/../../host.head.js', 'utf8');
const { JsInstrument, JsDebug } = new Function(head.slice(head.indexOf('const HISTORY'), head.indexOf('// --- Ruby')) + src + ';return { JsInstrument, JsDebug };')();
const list = []; (function walk(d) { for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = d + '/' + e.name; if (e.isDirectory()) walk(p); else if (p.endsWith('.js') && !p.includes('_FIXTURE') && (!pat || p.includes(pat))) list.push(p); } })(T + '/test/language');
const H = {}, inc = f => H[f] ??= fs.readFileSync(T + '/harness/' + f, 'utf8');
let ok = 0, left = 0, n = 0; const bad = [];
globalThis.prompt = () => 'into';
process.on('unhandledRejection', () => {});
async function once(code, meta, debug) {
  let done; const end = new Promise(r => done = r), ctx = vm.createContext({ setTimeout, print: s => { if (/^Test262:/.test(s)) done(s === 'Test262:AsyncTestComplete' ? null : s); } });
  vm.runInContext('var $262={global:globalThis,createRealm(){throw new Error("no")},evalScript(){throw new Error("no")},detachArrayBuffer(){throw new Error("no")},gc(){}};', ctx);
  const files = ['assert.js', 'sta.js', ...(meta.async ? ['doneprintHandle.js'] : []), ...meta.includes];
  try { for (const f of files) vm.runInContext(inc(f), ctx); } catch (e) { return 'harness'; }
  if (debug) { const all = { stops: [], funcs: 0 }; const d = new JsDebug({ bps: {}, first: true }, all); d.hooks(ctx); code = new JsInstrument(ts, 'a.js', code, null, all).run(); }
  code = '(function(){' + (meta.strict ? '"use strict";' : '') + code + '\n}).call({})';
  try { vm.runInContext(code, ctx, { timeout: 20000 }); } catch (e) { return String(e && e.name) + ': ' + String(e && e.message); }
  return meta.async ? Promise.race([end, new Promise(r => setTimeout(() => r('no end'), 800))]) : null;
}
for (const f of list) {
  const t = fs.readFileSync(f, 'utf8'), m = /\/\*---([\s\S]*?)---\*\//.exec(t), y = m ? m[1] : '';
  if (/negative:|flags: \[.*(raw|module)/.test(y) || /\btoString\(\)|import\(|\bcaller\b|TCO/.test(t)) { left++; continue; }
  const meta = { async: /flags: \[.*async/.test(y), strict: /onlyStrict/.test(y), includes: (/includes: \[(.*?)\]/.exec(y)?.[1] || '').split(',').map(s => s.trim()).filter(Boolean) };
  const a = await once(t, meta, false); if (a) { left++; continue; }
  const b = await once(t, meta, true); if (b) { bad.push(f); console.log(f.slice(T.length + 15) + '\n   ' + b.slice(0, 160)); } else ok++;
}
console.log(ok + ' ok, ' + bad.length + ' different, ' + left + ' left out'); process.exit(0);
