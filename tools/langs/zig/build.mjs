// Makes zig.bin: node build.mjs <lab with node_modules/pyodide and build/zig/zig.tgz> (clang and wasm-ld of the system), then pack.py.
// zig.bin: compiler_rt compiled by zig and the functions of the debugger (dbg.c)
import fs from 'fs'; import zlib from 'zlib'; import path from 'path'; import { execFileSync } from 'child_process';
const here = path.dirname(new URL(import.meta.url).pathname), out = here + '/zig.bin', enc = new TextEncoder();
const write = l => { const index = enc.encode(JSON.stringify(l.map(e => [e[0], e[1].length]))), n = new Uint8Array(4); new DataView(n.buffer).setUint32(0, index.length, true); fs.writeFileSync(out, zlib.gzipSync(Buffer.concat([n, index, ...l.map(e => e[1])]), { level: 9 })); };
execFileSync('clang', ['--target=wasm32', '-O1', '-c', here + '/dbg.c', '-o', '/tmp/idle-zig-dbg.o']);
const dbg = ['/dbg.o', fs.readFileSync('/tmp/idle-zig-dbg.o')];
write([dbg]);
try { execFileSync('python3', [here + '/../pack.py', here + '/../../../idle-pro.swiftpm', '--host', '--check'], { stdio: 'ignore' }); } catch (e) {}
const { zigLab } = await import('../test.mjs');
zigLab.all = true;
const kit = await zigLab.start('pyapp://localhost/lang/'), f = kit.fs;
f.put('/w/a.zig', 'pub fn main() void {}\n');
let r = await zigLab.tool(kit, ['build-exe', '/w/a.zig', '-target', 'wasm32-wasi', '-ODebug', '-femit-bin=/o/a.wasm'], '/w');
const crt = Array.from(f.m.keys()).find(k => /^\/cache\/o\/.*\/libcompiler_rt\.a$/.test(k));
if (r.code || !crt) throw new Error(r.text || 'no compiler_rt');
const rt = f.read(crt).slice();
write([dbg, ['/crt.a', rt]]);
console.log('zig.bin', fs.statSync(out).size);
process.exit(0);
