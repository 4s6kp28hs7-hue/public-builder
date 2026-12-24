// JavaScript and TypeScript in the debugger: node j1.mjs <lab> [name] (see ../../web.mjs)
const { run, show, line, close } = await import('../../web.mjs');
const only = process.argv[3];
const D = async (n, f, main, bps, cmds, o = {}) => { if (only && !n.includes(only)) return; console.log('== ' + n); const r = await run({ lang: 'javascript', file: main, args: [], debug: { bps, first: !Object.keys(bps).length } }, f, o.dir || '', o.in || [], cmds); r.pauses.forEach(p => console.log('  @ ' + line(p))); show(r); return r; };
await D('steps', { 'a.js': `'use strict';
const { sq } = require('./util');
let n = 3
const o = { a: 1, f(x) { return x + this.a } }
class Dog {
  #s = 1; age = 2;
  constructor(name) { this.name = name; }
  get up() { return this.name.toUpperCase(); }
  bark(k) {
    let s = '';
    for (let i = 0; i < k; i++) s += 'bau ';
    return s + this.up;
  }
}
const d = new Dog('Rex');
console.log(d.bark(2), sq(n), o.f(1));
if (n > 2) console.log('big'); else console.log('small');
const l = [1, 2, 3].map(x => x * n);
outer: for (const a of l) { for (const b of l) { if (b > a) continue outer; } }
let q = 0; do q++; while (q < 3)
switch (q) { case 3: q = 10; break; default: q = 0 }
try { null.x } catch (e) { console.log(e.message) } finally { q++ }
console.log(l, q);
`, 'util.js': `exports.sq = x => x * x;\n` }, 'a.js', {}, Array(70).fill('into'));
await D('breakpoints, eval, watch, out, back', { 'p/a.js': `function f(a, b) {
  const c = a + b;
  return c;
}
let t = 1;
t = f(t, 2);
console.log(t);
for (let i = 0; i < 3e6; i++) t++;
console.log(t);
` }, 'a.js', { 'p/a.js': [2, 9] }, ['watches:["a * 10","zz","c"]', 'eval:a = 5', 'eval:({ a, b })', 'eval:let z = 3', 'eval:f', 'eval:1 +', 'over', 'back', 'over', 'out', 'continue', 'eval:t', 'continue'], { dir: 'p' });
await D('async', { 'a.js': `const wait = (ms) => new Promise(r => setTimeout(r, ms));
async function w(n) {
  const a = n;
  await wait(n);
  const b = g(a);
  return b;
}
function g(x) {
  return x * 2;
}
(async () => {
  const r = await Promise.all([w(1), w(20)]);
  console.log(r, await w(2));
  for await (const y of ag()) g(y);
})();
async function* ag() { yield 1; await wait(1); yield g(2); }
function* gen() { const z = yield g(1); console.log(z); }
const it = gen(); it.next(); g(0); it.next('hi');
setTimeout(() => { g(7); }, 60);
` }, 'a.js', { 'a.js': [9] }, []);
await D('typescript', { 'a.ts': `import { Shape, area } from './geo';
interface P { x: number; y: number }
enum Color { Red, Green }

const s: Shape = { kind: 'circle', r: 2 };
const p: P = { x: 1, y: Color.Green };
function norm(v: P): number {
  const q = v.x ** 2
    + v.y ** 2;
  return Math.sqrt(q);
}
console.log(area(s).toFixed(2), norm(p).toFixed(3));
throw new Error('boom');
`, 'geo.ts': `export type Shape = { kind: 'circle'; r: number } | { kind: 'sq'; l: number };

export function area(s: Shape): number {
  switch (s.kind) {
    case 'circle': return Math.PI * s.r ** 2;
    case 'sq': return s.l ** 2;
  }
}
` }, 'a.ts', { 'a.ts': [10], 'geo.ts': [5] }, ['over', 'over', 'over', 'over', 'over', 'over', 'over']);
await D('imports of TypeScript', { 'a.ts': `import def, { media as m, type Voto, K } from './voti';
import * as tutto from './voti';
const v: Voto[] = [{ valore: 27 }, { valore: 30 }];
function f(m: number) {
  return m + 1;
}
console.log(m(v), def(2), f(3), tutto.K, K);
`, 'voti.ts': `export interface Voto { valore: number }
export const K = 7;
export function media(v: Voto[]): number { return v.reduce((s, x) => s + x.valore, 0) / v.length; }
export default (x: number) => x * 2;
` }, 'a.ts', { 'a.ts': [5, 7] }, ['eval:m(v) + def(4)', 'eval:const z = K + 1', 'eval:v = 3', 'eval:tutto.K', 'eval:"m"', 'continue', 'eval:m * 10', 'eval:m = 9', 'eval:K']);
await D('type error', { 'a.ts': `const x: number = 'a';\n` }, 'a.ts', {}, []);
await D('syntax error', { 'a.js': `let a = 1;\nlet b = ;\n` }, 'a.js', {}, []);
await D('stop', { 'a.js': `setInterval(() => console.log('no'), 5);\nlet a = 1;\nconsole.log('no');` }, 'a.js', { 'a.js': [2] }, ['stop']);
await D('error', { 'a.js': `function k(a) {\n  return a.b.c;\n}\n\nk({});` }, 'a.js', {}, ['continue']);
await D('first line, empty and values', { 'a.js': `const v = [new Map([[1, { a: 2 }]]), new Set('ab'), new Date(0), /x/g, new Uint8Array(3), Symbol('s'), 5n, null, undefined, x => x, class A {}, new Error('e'), new Promise(() => {}), [1, [2, [3, [4]]]]];
v;
` }, 'a.js', { 'a.js': [2] }, []);
await close(); process.exit(0);
