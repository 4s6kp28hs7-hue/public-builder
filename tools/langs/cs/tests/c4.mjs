// The call stack of the C# debugger: node c4.mjs <lab> (see ../../web.mjs). Every pause must have exactly the callers written here
const { run, close } = await import('../../web.mjs');
let bad = 0;
const D = async (n, main, f, bps, want, cmds = []) => {
  const r = await run({ lang: 'csharp', file: main, args: [], debug: { bps: { [main]: bps }, first: false } }, f, '', [], cmds);
  const got = r.pauses.filter(p => !p.eval).map(p => p.stack.map(x => x[0] + ':' + x[1]).join(' < ')), out = r.out.filter(x => x[0] !== 'info').map(x => x[1]).join('|');
  const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) bad++;
  console.log((ok ? 'ok   ' : 'BAD  ') + n + (ok ? '' : '\n  got  ' + got.join('\n       ') + '\n  want ' + want.join('\n       ')) + '\n  ' + out.slice(0, 300));
};
const Shop = `
record Item(string Name, decimal Price, int Count) { public decimal Total => Price * Count; }
class Cart {
  readonly List<Item> l = new();
  public void Add(Item i) {
    var a = Total;
    l.Add(i);
  }
  public decimal Total => l.Sum(p => p.Total);
}`;
// a Main that isn't async, and one that is
for (const wait of ['', 'await Task.Delay(1);']) {
  await D('method with arguments ' + wait, 'a.cs', { 'a.cs': `var c = new Cart();\nc.Add(new Item("a", 1.5m, 4));\nc.Add(new Item("b", 2.5m, 4));\n${wait}\nConsole.WriteLine(c.Total);${Shop}` }, [11],
    ['Cart.Add:11 < <Main>:2', 'Cart.Add:11 < <Main>:3']);
  await D('two calls in a statement ' + wait, 'a.cs', { 'a.cs': `int A() {\n  int q = 1;\n  return q;\n}\nint B(int x, long y, decimal z) {\n  int q = x;\n  return q;\n}\n${wait}\nConsole.WriteLine(A() + B(1, 2, 3) + A());\nConsole.WriteLine(B(1, 2, 3) + A());` }, [2, 6],
    ['A:2 < <Main>:10', 'B:6 < <Main>:10', 'A:2 < <Main>:10', 'B:6 < <Main>:11', 'A:2 < <Main>:11']);
}
await D('async, one after the other and together', 'a.cs', { 'a.cs': `int F(int x) {\n  int y = x;\n  return y;\n}
async Task<int> W(int n) {
  F(n);
  await Task.Delay(n);
  F(n + 1);
  return n;
}
await W(1);
F(50);
var a = W(20); var b = W(60);
F(60);
await a; await b;
F(70);` }, [2],
  ['F:2 < W:6 < <Main>:11', 'F:2 < W:8 < <Main>:11', 'F:2 < <Main>:12', 'F:2 < W:6 < <Main>:13', 'F:2 < W:6 < <Main>:13', 'F:2 < <Main>:14', 'F:2 < W:8 < <Main>:15', 'F:2 < W:8 < <Main>:15', 'F:2 < <Main>:16']);
await D('async that calls itself', 'a.cs', { 'a.cs': `int F(int x) {\n  int y = x;\n  return y;\n}
async Task R(int n) {
  if (n == 0) return;
  await R(n - 1);
  await Task.Yield();
  F(n);
}
await R(2);` }, [2, 6], ['R:6 < <Main>:11', 'R:6 < R:7 < <Main>:11', 'R:6 < R:7 < R:7 < <Main>:11', 'F:2 < R:9 < R:7 < <Main>:11', 'F:2 < R:9 < <Main>:11']);
await D('iterator in a loop', 'a.cs', { 'a.cs': `int F(int x, int z) {\n  int y = x;\n  return y;\n}
IEnumerable<int> P(int n) {
  while (true) {
    yield return F(n, 1);
    if (++n > 1) yield break;
  }
}
foreach (var p in P(0))
  F(p, 2);
await foreach (var p in Q()) F(p, 3);
async IAsyncEnumerable<int> Q() { yield return 1; await Task.Delay(1); yield return F(2, 2); }` }, [2],
  ['F:2 < P:7 < <Main>:11', 'F:2 < <Main>:12', 'F:2 < P:7 < <Main>:12', 'F:2 < <Main>:12', 'F:2 < <Main>:13', 'F:2 < Q:14 < <Main>:13', 'F:2 < <Main>:13']);
await D('step over after an await', 'a.cs', { 'a.cs': `int F(int x) {\n  int y = x;\n  return y;\n}
async Task<int> W(int n) {
  await Task.Delay(n);
  int a = F(n + 1);
  int b = F(a);
  return b;
}
int z = await W(1);
Console.WriteLine(z);` }, [7], ['W:7 < <Main>:11', 'W:8 < <Main>:11', 'W:9 < <Main>:11', '<Main>:12'], ['over', 'over', 'over']);
console.log(bad ? bad + ' BAD' : 'all ok');
await close(); process.exit(bad ? 1 : 0);
