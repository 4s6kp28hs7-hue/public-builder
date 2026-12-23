// C# in the debugger: node c2.mjs <lab> [name] (see ../../web.mjs)
const { run, show, line, close } = await import('../../web.mjs');
const only = process.argv[3];
const D = async (n, f, main, bps, cmds, o = {}) => { if (only && !n.includes(only)) return; console.log('== ' + n); const r = await run({ lang: 'csharp', file: main, args: [], debug: { bps, first: !Object.keys(bps).length } }, f, o.dir || '', o.in || [], cmds); r.pauses.forEach(p => console.log('  @ ' + line(p))); show(r); return r; };
const A = `using System.Text;
var d = new Dog("Rex") { Age = 3 };
int[] l = [1, 2];
Console.WriteLine(d.Speak(2));
int r = Add(3, 4);
for (int i = 0; i < 3; i++) {
  r += i;
}
Func<int, int> f = x => x * 2;
Console.WriteLine(f(4));
if (r > 5) Console.WriteLine($"end {r}");
else Console.WriteLine("no");
int Add(int a, int b) {
  int c = a + b;
  return c;
}
class Dog(string name) {
  static int count = 0;
  const int Legs = 4;
  private string secret = "s";
  public int Age { get; set; }
  public string Name => name.ToUpper();
  public string Speak(int n) {
    var s = new StringBuilder();
    count++;
    while (n-- > 0) s.Append("bau ");
    return s + Name;
  }
}
`;
await D('steps', { 'a.cs': A }, 'a.cs', {}, ['over', 'over', 'into', 'over', 'over', 'over', 'over', 'into', 'into', 'out', 'into', 'over', 'out', 'over', 'over', 'over', 'back', 'back', 'over', 'over', 'over', 'over', 'over', 'over', 'into', 'into', 'over', 'over', 'over', 'over', 'over', 'over']);
await D('breakpoints, eval, watch', { 'a.cs': A }, 'a.cs', { 'a.cs': [27, 7] }, ['watches:["n * 10","Name + Age","zz","count"]', 'eval:n = 9', 'eval:secret', 'eval:this.Age = 30', 'eval:s.Append("!")', 'eval:nope()', 'eval:1 +', 'eval:Console.WriteLine("x")', 'eval:throw new Exception("boh")', 'eval:new[]{1,2}.Select(q => q + n).ToList()', 'eval:Dog.Legs', 'eval:int.Parse("a")', 'eval:n / 0', 'eval:new Dog("Z").Speak(1)', 'continue', 'eval:r = 100', 'eval:Add(2, i)', 'eval:d', 'eval:l.Sum()', 'eval:var q = 5', 'continue', 'continue', 'continue']);
await D('other files', { 'p/a.cs': `using System;\nnamespace N {\n  class P {\n    static void Main() {\n      int x = T.F(1);\n      Console.WriteLine(x);\n    }\n  }\n}`, 'p/t.cs': `namespace N;\nstatic class T {\n  public static int F(int n) {\n    int m = n + 1;\n    return m;\n  }\n}` }, 'a.cs', { 'p/t.cs': [5] }, ['eval:m * n', 'over', 'over', 'over'], { dir: 'p' });
await D('long loop', { 'a.cs': `long s = 0;\nfor (int i = 0; i < 3000000; i++) {\n  s += i;\n}\nConsole.WriteLine(s);\nint z = 1;\n` }, 'a.cs', { 'a.cs': [1, 6] }, ['continue', 'continue']);
await D('step over a long call', { 'a.cs': `static long W() {\n  long s = 0;\n  for (int i = 0; i < 2000000; i++) {\n    s += i;\n  }\n  return s;\n}\nvar a = W();\nConsole.WriteLine(a);\n` }, 'a.cs', {}, ['over', 'over', 'over']);
await D('step out of a loop', { 'a.cs': `static int W(int n) {\n  int s = 0;\n  for (int i = 0; i < 500000; i++)\n    s += X(i);\n  return s;\n}\nstatic int X(int i) => i % 2;\nvar a = W(1);\nConsole.WriteLine(a);\n` }, 'a.cs', { 'a.cs': [2] }, ['out', 'over', 'over']);
await D('kinds of code', { 'a.cs': `using System.Collections;
foreach (var (k, v) in new Dictionary<string, int> { ["a"] = 1 }) {
  Console.WriteLine(k + v);
}
foreach (var x in It()) Console.WriteLine(x);
if (int.TryParse("5", out var p) && p is > 3 and var q) Console.WriteLine(p + q);
object o = "txt";
switch (o) {
  case string s when s.Length > 2:
    Console.WriteLine(s);
    break;
  default: break;
}
try { throw new ArgumentException("no"); }
catch (ArgumentException e) { Console.WriteLine(e.Message); }
finally { Console.WriteLine("fin"); }
await Later();
Span<int> sp = stackalloc int[2];
sp[0] = 7;
int u;
u = sp[0];
var an = new { A = 1, B = "due" };
var st = new P2 { X = 1 };
st.Move(2);
Console.WriteLine(an.A + st.X + u);
IEnumerable<int> It() {
  yield return 1;
  yield return 2;
}
async Task Later() {
  int w = 1;
  await Task.Delay(1);
  Console.WriteLine("later " + w);
}
struct P2 { public int X; public void Move(int d) { X += d; Console.WriteLine(X); } }
` }, 'a.cs', {}, Array(60).fill('into'));
await D('eval of things without a name', { 'a.cs': `var an = new { A = 1 };\nvoid G<T>(T t) {\n  Console.WriteLine(t);\n}\nG("s");\nstring? s = null;\nint? n = 3;\nConsole.WriteLine(an);\n` }, 'a.cs', { 'a.cs': [3, 8] }, ['eval:t.Length', 'continue', 'eval:an.A + 1', 'eval:n + 1', 'eval:s ?? "nullo"', 'eval:n = null', 'continue']);
await D('stop', { 'a.cs': `try {\n  int a = 1;\n  Console.WriteLine("no");\n} catch (Exception) { Console.WriteLine("no"); }` }, 'a.cs', {}, ['into', 'stop']);
await D('exception', { 'a.cs': `int a = 0;\nint b = 5 / a;\n` }, 'a.cs', {}, ['over', 'over']);
await D('input', { 'a.cs': `Console.Write("n? ");\nvar n = Console.ReadLine();\nConsole.WriteLine(n);` }, 'a.cs', {}, ['over', 'over', 'over'], { in: ['5'] });
await D('threads', { 'a.cs': `var t = new Thread(() => {\n  int k = 1;\n  Console.WriteLine(k);\n});\nt.Start();\nt.Join();\nConsole.WriteLine("end");` }, 'a.cs', { 'a.cs': [3] }, ['over', 'over', 'over', 'over']);
await D('values', { 'a.cs': `var a = new object[] { 1, 2.0, 'c', "q\\"", null, true, 1.5m, DayOfWeek.Monday, new DateTime(2024, 1, 2), (1, "b"), new List<int> { 1 }, new Dictionary<string, int[]> { ["k"] = [1, 2] } };\nvar n = new Node(); n.Next = n;\nvar q = Enumerable.Range(1, 3).Where(x => x > 1);\nvar big = Enumerable.Range(1, 2000).ToArray(); var g = new int[2, 2]; var r = new R(1, "x"); Action act = () => { };\nConsole.WriteLine();\nclass Node { public Node Next; int v = 1; } record R(int A, string B);` }, 'a.cs', { 'a.cs': [5] }, []);
await close(); process.exit(0);
