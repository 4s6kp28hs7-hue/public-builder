// host.js in a browser, with the real Pyodide: C# needs one (.NET starts with modules of a page). Used like test.mjs:
//   const { run, show, line, close } = await import('../../web.mjs')     node test <lab>   (WEBKIT=1: WebKit instead of Chrome)
// lab: node_modules/pyodide, build/ with the downloaded files (build/csharp/net.tgz). Playwright, or WebKitWebDriver of the system.
import fs from 'fs'; import http from 'http'; import path from 'path'; import { spawn, execSync } from 'child_process'; import { createRequire } from 'module';
const lab = path.resolve(process.argv[2] || '.'), here = path.dirname(new URL(import.meta.url).pathname);
// what the app has in its Swift files: runJS (PythonRuntime.swift) and the page code of TypeScript (TSRuntime.swift)
const app = here + '/../../idle-pro.swiftpm/', py = fs.readFileSync(app + 'PythonRuntime.swift', 'utf8'), tsr = fs.readFileSync(app + 'TSRuntime.swift', 'utf8');
const js = py.slice(py.indexOf('    let jsFrame = null;'), py.indexOf('    // --- SQL files (.sql)')) + '\nwindow.runJS = runJS;';
const tsHost = tsr.slice(tsr.indexOf('hostJS = #"""') + 13, tsr.lastIndexOf('\n"""#'));
const page = `<!doctype html><script src="/py/pyodide.js"></script><script>
window.IDLE_LANG_BASE = '/lang/'; window.IDLE_TS_BASE = '/ts/';
let out, answers, cmds, pauses, finish;
window.post = function (k, v) { if (k === 'done') finish(); else out.push([k, v]); };
window.prompt = function (t) { if (t.startsWith('@@DBG@@')) { pauses.push(JSON.parse(t.slice(7))); return cmds.length ? cmds.shift() : 'continue'; } out.push(['ask', t]); return answers.length ? answers.shift() : null; };
window.collectFiles = function () {};
window.syncFiles = async function (files, dir) { const FS = pyodide.FS; pyodide.runPython('import os,shutil;os.chdir("/");shutil.rmtree("/home/pyodide/ws",True);os.makedirs("/home/pyodide/ws")');
  for (const [f, t] of Object.entries(JSON.parse(files))) { FS.mkdirTree(('/home/pyodide/ws/' + f).replace(/[^/]*$/, '')); FS.writeFile('/home/pyodide/ws/' + f, t); } FS.mkdirTree('/home/pyodide/ws/' + dir); FS.chdir('/home/pyodide/ws/' + dir); };
window.tree = function () { return JSON.parse(pyodide.runPython('import json,os\\njson.dumps({os.path.relpath(os.path.join(d,f),"/home/pyodide/ws"):open(os.path.join(d,f),"rb").read().decode("utf-8","replace")[:2000] for d,_,l in os.walk("/home/pyodide/ws") for f in l})')); };
window.test = async function (o, files, dir, a, c) { out = []; answers = a; cmds = c; pauses = []; const t = performance.now(), done = new Promise(function (r) { finish = r; });
  if (o.wasm && !o.debug) runWasm(o.wasm, JSON.stringify(files), dir, o.file, o.args || []); else if (o.wasm) debugC(o.wasm, JSON.stringify(files), dir, o.file, o.args || [], o.debug); else runLang(JSON.stringify(files), dir, o); await done; return { out: out, pauses: pauses, ms: Math.round(performance.now() - t), files: tree() }; };
loadPyodide({ indexURL: '/py/' }).then(function (p) { window.pyodide = p; window.ok = true; }, function (e) { document.title = String(e); });
${js}
</script><script src="/lang/host.js"></script>`;
const kinds = { '.js': 'text/javascript', '.mjs': 'text/javascript', '.wasm': 'application/wasm', '.json': 'application/json' };
const server = http.createServer((q, s) => {
  const u = decodeURIComponent(q.url.split('?')[0]);
  if (u === '/ts/host.js') { s.writeHead(200, { 'content-type': 'text/javascript' }); s.end(tsHost); return; }
  if (u === '/ts/typescript.tar.gz') { s.writeHead(200); s.end(fs.readFileSync(app + 'Assets.xcassets/TypeScript.dataset/typescript.tar.gz')); return; }
  if (u === '/') { s.writeHead(200, { 'content-type': 'text/html; charset=utf-8' }); s.end(page); return; }
  const n = u.replace(/^\/(lang|py)\//, ''), f = (u.startsWith('/py/') ? [lab + '/node_modules/pyodide/' + n] : [here, here + '/java', here + '/go', here + '/php', here + '/perl', here + '/zig', here + '/cs', lab + '/build'].map(d => d + '/' + n)).find(x => fs.existsSync(x) && fs.statSync(x).isFile());
  if (!f) { s.writeHead(404); s.end(); return; }
  s.writeHead(200, { 'content-type': kinds[path.extname(f)] || 'application/octet-stream' }); fs.createReadStream(f).pipe(s);
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
const url = 'http://127.0.0.1:' + server.address().port + '/';
let ask, close;
if (process.env.WEBKIT) {
  const port = 9500 + Math.floor(Math.random() * 400), driver = spawn('xvfb-run', ['-a', 'WebKitWebDriver', '--port=' + port], { stdio: 'ignore', detached: true });
  const call = async (m, p, b) => { const r = await (await fetch('http://127.0.0.1:' + port + p, { method: m, body: b ? JSON.stringify(b) : undefined })).json(); if (r.value && r.value.error) throw new Error(r.value.error + ': ' + r.value.message); return r.value; };
  for (let i = 0; i < 50; i++) { try { await call('GET', '/status'); break; } catch (e) { await new Promise(r => setTimeout(r, 200)); } }
  const s = await call('POST', '/session', { capabilities: { alwaysMatch: { 'webkitgtk:browserOptions': { binary: process.env.WEBKIT_BROWSER || execSync('ls /usr/lib/*/webkit2gtk-4.1/MiniBrowser /usr/lib/*/webkitgtk-6.0/MiniBrowser 2>/dev/null | head -1').toString().trim(), args: ['--automation'] } } } });
  await call('POST', `/session/${s.sessionId}/timeouts`, { script: 600000, pageLoad: 60000 });
  await call('POST', `/session/${s.sessionId}/url`, { url });
  ask = (f, ...a) => call('POST', `/session/${s.sessionId}/execute/async`, { script: `const cb = arguments[arguments.length - 1]; (async () => (${f})(...JSON.parse(arguments[0])))().then(v => cb(JSON.stringify(v === undefined ? null : v)), e => cb(JSON.stringify({ failed: String(e) })));`, args: [JSON.stringify(a)] }).then(JSON.parse);
  close = async () => { try { await call('DELETE', '/session/' + s.sessionId); } catch (e) {} process.kill(-driver.pid); server.close(); };
} else {
  const root = execSync('npm root -g').toString().trim(), { chromium } = createRequire(root + '/x.js')('playwright');
  const b = await chromium.launch(), p = await b.newPage();
  p.on('pageerror', e => console.log('page error: ' + e)); if (process.env.LOG) p.on('console', m => console.log('console: ' + m.text().slice(0, 600)));
  await p.goto(url);
  ask = (f, ...a) => p.evaluate(`(${f})(...${JSON.stringify(a)})`);
  close = async () => { await b.close(); server.close(); };
}
for (let i = 0; !(await ask(() => window.ok === true)); i++) { if (i > 300) throw new Error('Pyodide did not start: ' + await ask(() => document.title)); await new Promise(r => setTimeout(r, 200)); }
export const run = (o, files, dir = '', a = [], c = []) => ask((o, f, d, a, c) => window.test(o, f, d, a, c), o, files, dir, a, c);
export const memory = () => ask(() => 0);
export { close, ask };
export const show = r => { for (const [k, v] of r.out) console.log('  ' + k.padEnd(6) + v); console.log('  (' + r.ms + ' ms)'); };
export const line = p => `${p.file}:${p.line} ${p.func} depth ${p.depth} locals ${JSON.stringify(p.locals.map(v => v[0] + ':' + v[1] + '=' + v[2]))} globals ${JSON.stringify(p.globals.map(v => v[0] + '=' + v[2]))} stack ${JSON.stringify(p.stack)} watch ${JSON.stringify(p.watch)} ${p.eval ? 'eval ' + JSON.stringify(p.eval) : ''}${p.replay ? ' REPLAY' : ''}`;
