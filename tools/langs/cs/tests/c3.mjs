// The C# programs of the tests of Mono, run and then debugged: node c3.mjs <lab> <mono/mcs/tests> <pattern> [from] [to]
// The ones that Roslyn doesn't accept (old rules, other files needed) are left out.
import fs from 'fs';
const { run, close, ask } = await import('../../web.mjs');
const dir = process.argv[3], re = new RegExp(process.argv[4]), from = +(process.argv[5] || 0), to = +(process.argv[6] || 1e9);
const list = fs.readdirSync(dir).filter(f => f.endsWith('.cs') && re.test(f)).sort((a, b) => a.localeCompare(b, 'en', { numeric: true })).slice(from, to);
let ok = 0, left = 0, dropped = 0; const bad = [], refused = [];
const text = r => r.out.filter(x => x[0] === 'out' || x[0] === 'err').map(x => x[1]).join('\n') + '\n' + r.out.filter(x => x[0] === 'info' && /exited/.test(x[1])).map(x => x[1]).join();
const timed = (p, f) => Promise.race([p, new Promise((_, no) => setTimeout(() => no(new Error('no end: ' + f)), 40000))]);
for (const f of list) {
  const src = fs.readFileSync(dir + '/' + f, 'utf8').replace(/^\ufeff/, '');
  if (!/\bMain\s*\(/.test(src) || /DllImport|Thread\.Abort|AppDomain\.Create|GetTotalMemory|GC\.Collect|Process\.|MarshalByRef/.test(src)) { left++; continue; }
  const files = { [f]: src };
  const a = await timed(run({ lang: 'csharp', file: f, args: [] }, files), f);
  if (a.out.some(x => x[0] === 'err' && /: error CS\d+|^error CS/.test(x[1]))) { left++; continue; }
  const b = await timed(run({ lang: 'csharp', file: f, args: [], debug: { bps: { 'x.cs': [1] }, first: false } }, files), f);
  const n = await ask(() => window.idleStops);
  if (n) { dropped += n; refused.push(f + ':' + n); }
  const good = !/exited|went wrong|Runtime error|Stack overflow/.test(text(a)), same = text(a) === text(b);
  if (good && same) ok++; else { bad.push(f); console.log(`${f}: ${good ? '' : 'RUN '}${same ? '' : 'DEBUG'}\n   ${text(a).trim().slice(0, 300).replace(/\n/g, ' | ')}${same ? '' : '\n   ' + text(b).trim().slice(0, 400).replace(/\n/g, ' | ')}`); }
}
console.log(`${ok} ok, ${bad.length} different, ${left} left out; stops refused: ${dropped} in ${refused.length} programs: ${refused.join(' ').slice(0, 1500)}`);
await close(); process.exit(0);
