// The tests of perl itself (t/op, t/re, lib…): node p2.mjs <lab> <perl source> [pattern]: each prints TAP. Then again under the debugger
import fs from 'fs'; import path from 'path';
const { run } = await import('../../test.mjs'); const src = process.argv[3], pat = new RegExp(process.argv[4] || '.');
const list = []; for (const d of ['t/base', 't/cmd', 't/comp', 't/op', 't/re', 't/uni', 't/lib/feature', 'cpan/JSON-PP/t', 'cpan/Scalar-List-Utils/t', 'dist/Data-Dumper/t', 'dist/Storable/t', 'cpan/Text-Tabs+Wrap/t']) try { for (const f of fs.readdirSync(src + '/' + d)) if (f.endsWith('.t') && pat.test(d + '/' + f)) list.push(d + '/' + f); } catch (e) {}
const fix = t => t.replace(/@INC\s*=\s*[^;]+;/g, ';').replace(/set_up_inc\s*\([^;]*\);/g, ';');
const kit = {}; for (const f of ['t/test.pl', 't/charset_tools.pl', 't/loc_tools.pl', 't/re/re_tests', 't/lib/common.pl']) kit[f] = fs.readFileSync(src + '/' + f, 'utf8');
let ok = 0, bad = 0, skip = 0, dbg = 0; const fails = [];
const tap = r => { const o = r.out.filter(x => x[0] === 'out').map(x => x[1]); const plan = o.find(l => /^1\.\.\d+/.test(l)); return { n: plan ? +plan.slice(3).split(' ')[0] : -1, skip: /skip/i.test(plan || ''), good: o.filter(l => /^ok \d+/.test(l)).length, no: o.filter(l => /^not ok \d+/.test(l) && !/# TODO/i.test(l)).length }; };
for (const f of list) {
  const dir = f.startsWith('t/') ? 't' : path.dirname(path.dirname(f)), files = { ...kit, [f]: fix(fs.readFileSync(src + '/' + f, 'utf8')) };
  for (const extra of fs.readdirSync(path.dirname(src + '/' + f))) if (/\.(pl|pm|inc)$/.test(extra)) files[path.dirname(f) + '/' + extra] = fs.readFileSync(path.dirname(src + '/' + f) + '/' + extra, 'utf8');
  const go = d => Promise.race([run({ lang: 'perl', file: f.slice(dir.length + 1), args: [], debug: d ? { bps: { 'x.pl': [1] }, first: false } : null }, files, dir), new Promise(r => setTimeout(() => r(null), 60000))]);
  const a = await go(false); if (!a) { console.log(f + ' no end'); break; } const x = tap(a);
  if (x.skip || x.n === 0) { skip++; continue; }
  const good = x.n > 0 ? x.good + x.no >= x.n && !x.no : x.good > 0 && !x.no; if (good) ok++; else { bad++; fails.push(`${f} ${x.good}/${x.n} no ${x.no} ${a.out.filter(l => l[0] === 'err').slice(-1).map(l => l[1].slice(0, 90))}`); }
  if (process.env.DBG && good) { const y = tap((await go(true)) || { out: [] }); if (y.good !== x.good) { dbg++; console.log('DEBUG ' + f + ' ' + x.good + ' → ' + y.good); } }
}
console.log(fails.join('\n')); console.log(`${ok} ok, ${bad} not, ${skip} skipped, ${dbg} different in the debugger`); process.exit(0);
