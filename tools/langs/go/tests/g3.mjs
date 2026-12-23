// node tools/langs/go/tests/g3.mjs <lab> <GOROOT/test> [step]: the programs of Go's own tests, run and debugged; tells the ones that differ
import { run } from '../../test.mjs';
import fs from 'fs';
const root = process.argv[3], step = +(process.argv[4] || 1), from = +(process.argv[5] || 0);
const l = [];
for (const d of ['', 'ken/', 'chan/', 'typeparam/', 'interface/', 'fixedbugs/']) for (const f of fs.readdirSync(root + '/' + d).sort()) if (f.endsWith('.go')) { const t = fs.readFileSync(root + '/' + d + f, 'utf8'); if (/^\/\/ run\s*\n/m.test(t.slice(0, 400)) && t.startsWith('// run\n') && !/finprofiled/.test(f) && !/go:build|os\/exec|import "C"/.test(t)) l.push([d + f, t]); }
let n = 0, bad = 0;
for (let i = from; i < l.length; i += step) {
  const [f, t] = l[i], name = f.replace('/', '_'), want = fs.existsSync(root + '/' + f.replace(/\.go$/, '.out')) ? fs.readFileSync(root + '/' + f.replace(/\.go$/, '.out'), 'utf8') : '';
  const res = [];
  for (const debug of [null, { bps: {}, first: false }]) {
    const x = await run({ lang: 'go', args: [], file: 'a.go', debug }, { 'a.go': t.replace(/^package main_test/, 'package main') });
    res.push(x.out.filter(o => o[0] !== 'errat').map(o => o[1]).join('\n').trim() + (x.out.some(o => o[1].startsWith('The program exited')) ? ' EXIT' : ''));
  }
  n++;
  if (res[0] !== want.trim() || res[1] !== want.trim()) { bad++; console.log(`${f}: ${res[0] === want.trim() ? 'ok' : 'PLAIN ' + res[0].slice(0, 160).replace(/\n/g, '⏎')} | ${res[1] === want.trim() ? 'ok' : 'DEBUG ' + res[1].slice(0, 260).replace(/\n/g, '⏎')}`); }
}
console.log(n, 'programs of', l.length, bad, 'different');
process.exit(0);
