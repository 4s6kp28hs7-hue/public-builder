// Programs of C and C++ run as they are and then under the debugger (stepping through everything): node c2.mjs <lab> <clang> <eh> <folder of programs> [from] [to]
import fs from 'fs';
const { run, close } = await import('../../web.mjs'), { build } = await import('./build.mjs');
const dir = process.argv[5], list = fs.readdirSync(dir).filter(f => /\.(c|cpp|cc)$/.test(f)).sort().slice(+(process.argv[6] || 0), +(process.argv[7] || 1e9));
let ok = 0, left = 0, bad = 0;
const text = r => r.out.filter(x => x[0] === 'out' || x[0] === 'err' || x[0] === 'info').map(x => x[1]).join('\n');
for (const f of list) {
  const files = { [f]: fs.readFileSync(dir + '/' + f, 'utf8') }, cpp = !f.endsWith('.c'), flags = [cpp ? '-std=c++20' : '-std=gnu17', '-w'];
  const b = await build(process.argv[3], process.argv[4], files, [f], flags, true); if (!b.wasm) { left++; continue; }
  const b64 = Buffer.from(b.wasm).toString('base64');
  // without stops, and with a stop at every line
  const one = c => Promise.race([run({ wasm: b64, file: f, debug: { bps: c ? {} : { x: [1] }, first: !!c } }, files, '', [], c), new Promise(r => setTimeout(() => r(null), 60000))]);
  const a = await one(undefined), z = await one(Array(300).fill('into'));
  if (!a || !z) { console.log(f + ': no end'); bad++; break; }
  const odd = z.pauses.flatMap(p => p.locals).filter(v => /undefined|NaN|^\?$|object Object/.test(v[2]));
  if (text(a) !== text(z) || /can't read|Compile|validat|type mismatch/.test(text(a)) || odd.length || !z.pauses.length) { bad++; console.log(`${f}: ${z.pauses.length} stops ${JSON.stringify(odd.slice(0, 3))}\n   ${text(a).slice(0, 200)}\n   ${text(z).slice(0, 200)}`); } else ok++;
}
console.log(`${ok} ok, ${bad} different, ${left} not built`); await close(); process.exit(0);
