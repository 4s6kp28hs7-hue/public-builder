// C# programs: node c1.mjs <lab> [only the tests with this name] (see ../../web.mjs)
const { run, show, close } = await import('../../web.mjs');
const only = process.argv[3];
const T = async (n, f, main, o = {}, dir = '', a = []) => { if (only && !n.includes(only)) return; console.log('== ' + n); const r = await run({ lang: 'csharp', file: main, args: o.args || [], repl: o.repl, check: o.check, mode: o.mode, name: o.name, folder: o.folder }, typeof f === 'string' ? { [main]: f } : f, dir, a); show(r); for (const k of o.files || []) console.log('  file ' + k + ': ' + JSON.stringify(r.files[k])); return r; };
await T('hello', `Console.WriteLine("Ciao " + Environment.Version);\n`, 'a.cs');
await T('again', `Console.WriteLine("Ciao " + args.Length);\n`, 'a.cs', { args: ['x', 'y'] });
await T('language', `using System.Text.Json; using System.Text.RegularExpressions; using System.Numerics;
var dogs = new List<Dog> { new("Rex", 3), new("Fido", 5) };
foreach (var d in dogs.Where(d => d.Age > 2).OrderByDescending(d => d.Age)) Console.WriteLine($"{d.Name,-6}|{d.Age:D3} {d}");
Console.WriteLine(string.Join(", ", from x in Enumerable.Range(1, 5) where x % 2 == 1 select x * x));
int[] a = [3, 1, 2, .. new[] { 9, 8 }]; Array.Sort(a); Console.WriteLine(string.Join(' ', a[1..^1]));
Console.WriteLine(a switch { [1, .., var z] => $"list {z}", _ => "no" });
object o = 5.5; if (o is double q and > 5) Console.WriteLine($"double {q:F2} {q.ToString("C", new System.Globalization.CultureInfo("it-IT"))}");
Console.WriteLine(JsonSerializer.Serialize(dogs[0]) + " " + JsonSerializer.Deserialize<Dog>("{\\"Name\\":\\"Zoe\\",\\"Age\\":1}"));
Console.WriteLine(Regex.Replace("a1b22", @"\\d+", m => $"<{m.Value.Length}>") + " " + BigInteger.Pow(2, 100) + " " + 0.1m * 3 + " " + (0.1 + 0.2));
dynamic dy = "abc"; Console.WriteLine(dy.Length + 1);
Console.WriteLine(new DateTime(2024, 2, 28).AddDays(2).ToString("dddd d MMMM yyyy", new System.Globalization.CultureInfo("it-IT")));
var s = new Stack<int>(); s.Push(1); Console.WriteLine(s.TryPop(out var top) ? top : -1);
Console.WriteLine("abc".Twice().Shout + " " + new Box { V = 7 }.V); var (x1, y1) = (1, "due"); Console.WriteLine(x1 + y1);
Console.WriteLine(TimeZoneInfo.Local.Id + " " + DateTime.Now.Kind); int? n = null; n ??= 4; Console.WriteLine(n); goto end; end: Console.WriteLine(Dir.Up | Dir.Down);
unsafe { int k = 5; int* p = &k; *p += 1; Console.WriteLine(k); } Span<int> sp = stackalloc int[3]; sp[1] = 4; Console.WriteLine(sp[1] + sp.Length);
record Dog(string Name, int Age); [Flags] enum Dir { Up = 1, Down = 2 }
class Box { public int V { get; set => field = value * 2; } }
static class X { extension(string s) { public string Twice() => s + s; public string Shout => s.ToUpper() + "!"; } }`, 'a.cs');
await T('old style, input', `using System;
namespace Demo { class Program { static int Main(string[] args) {
  Console.Write("Nome? "); string n = Console.ReadLine(); Console.WriteLine("Ciao {0}", n);
  int a = int.Parse(Console.ReadLine()), b = Convert.ToInt32(Console.ReadLine()); Console.WriteLine(a + b);
  Console.ForegroundColor = ConsoleColor.Red; Console.Clear(); Console.WriteLine(Console.ForegroundColor); Console.ResetColor();
  Console.Write("Premi un tasto"); var k = Console.ReadKey(); Console.WriteLine(); Console.WriteLine(k.KeyChar + " " + k.Key); Console.Error.WriteLine("err");
  Console.WriteLine(Console.ReadLine() == null ? "fine" : "?"); return 3; } } }`, 'a.cs', {}, '', ['Ada', '20', '22', 'q']);
await T('errors', `int x = "a";\nConsole.WriteLin(x)\nfoo();`, 'a.cs');
await T('warnings', `int unused = 1;\nstring? s = null;\nConsole.WriteLine(s.Length == 1);`, 'a.cs');
await T('exception', { 'p/a.cs': `using System;\nclass P {\n  static void F(int n) {\n    int[] a = new int[2];\n    Console.WriteLine(a[n]);\n  }\n  static void Main() {\n    try { F(5); } catch (Exception e) { Console.WriteLine(e.StackTrace); }\n    G();\n  }\n  static void G() => throw new InvalidOperationException("rotto", new Exception("dentro"));\n}` }, 'a.cs', {}, 'p');
await T('several files', { 'a.cs': `using Tools;\nConsole.WriteLine(Calc.Sum(1, 2) + " " + new Part().A() + new Part().B());`, 'lib/calc.cs': `namespace Tools; public static class Calc { public static int Sum(int a, int b) => a + b; }`, 'part1.cs': `partial class Part { public int A() => 1; }`, 'part2.cs': `partial class Part { public int B() => 2; }`, 'other.cs': `Console.WriteLine("other"); class Calc {}`, 'old.cs': `class Old { static void Main() {} } class Part2 {}` }, 'a.cs');
await T('project', { 'App/App.csproj': `<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net8.0</TargetFramework><ImplicitUsings>enable</ImplicitUsings><Nullable>enable</Nullable></PropertyGroup><ItemGroup><PackageReference Include="Newtonsoft.Json" Version="13" /></ItemGroup></Project>`, 'App/Program.cs': `using App.Models;\nConsole.WriteLine(new User { Name = "Ada" });`, 'App/Models/User.cs': `namespace App.Models;\npublic record User { public required string Name { get; init; } }` }, '', {}, 'App');
await T('files', { 'd/a.cs': `Console.WriteLine(File.ReadAllText("in.txt").Trim() + Directory.GetCurrentDirectory()); File.WriteAllLines("out.txt", new[] { "uno", "due" }); File.AppendAllText("in.txt", "più\\n"); Directory.CreateDirectory("sub"); using (var w = new StreamWriter("sub/x.csv")) w.WriteLine("a;b"); File.Delete("old.txt"); foreach (var f in Directory.GetFiles(".").Order()) Console.WriteLine(f);`, 'd/in.txt': 'ciao\n', 'd/old.txt': 'x' }, 'a.cs', { files: ['d/out.txt', 'd/in.txt', 'd/sub/x.csv', 'd/old.txt'] }, 'd');
await T('async', `var w = System.Diagnostics.Stopwatch.StartNew(); async Task<int> F(int n) { await Task.Delay(100 * n); Console.WriteLine("f" + n); return n; }
var r = await Task.WhenAll(F(3), F(1), F(2)); Console.WriteLine(r.Sum() + " " + (w.ElapsedMilliseconds < 700));
await foreach (var x in G()) Console.Write(x + " "); Console.WriteLine(); async IAsyncEnumerable<int> G() { for (int i = 0; i < 3; i++) { await Task.Yield(); yield return i; } }
var c = System.Threading.Channels.Channel.CreateBounded<int>(1); var p = Task.Run(async () => { for (int i = 0; i < 4; i++) await c.Writer.WriteAsync(i); c.Writer.Complete(); }); int s = 0; await foreach (var i in c.Reader.ReadAllAsync()) s += i; Console.WriteLine(s);
Console.WriteLine(Task.Run(() => 42).Result); F(1).Wait(); Task.WaitAll(Task.Run(() => Console.WriteLine("t1")), Task.Run(() => Console.WriteLine("t2")));
using var cts = new CancellationTokenSource(50); try { await Task.Delay(5000, cts.Token); } catch (OperationCanceledException e) { Console.WriteLine(e.GetType().Name); }
try { await Task.Run(() => throw new Exception("in a task")); } catch (Exception e) { Console.WriteLine(e.Message); }
var sem = new SemaphoreSlim(2); await Task.WhenAll(Enumerable.Range(0, 4).Select(async i => { await sem.WaitAsync(); await Task.Delay(10); sem.Release(); })); Console.WriteLine("sem"); int ticks = 0; using (var t = new Timer(_ => ticks++, null, 0, 20)) Thread.Sleep(110); Console.WriteLine(ticks > 3);`, 'a.cs');
await T('threads', `int n = 0; object l = new(); var ts = Enumerable.Range(0, 4).Select(i => new Thread(() => { for (int k = 0; k < 1000; k++) lock (l) n++; }) { Name = "T" + i }).ToList(); ts.ForEach(t => t.Start()); ts.ForEach(t => t.Join()); Console.WriteLine(n + " " + ts[0].IsAlive + ts[0].ThreadState);
Parallel.For(0, 10, i => Interlocked.Add(ref n, i)); Console.WriteLine(n); Console.WriteLine(Enumerable.Range(1, 100).AsParallel().Where(x => x % 3 == 0).Sum());
bool done = false; var t2 = new Thread(() => { Console.WriteLine("in " + Thread.CurrentThread.Name); done = true; }) { Name = "two" }; t2.Start(); while (!done) Thread.Sleep(5); Console.WriteLine("seen " + (Thread.CurrentThread.Name ?? "main"));
var q = new System.Collections.Concurrent.BlockingCollection<int>(); var prod = new Thread(() => { for (int i = 0; i < 3; i++) q.Add(i); q.CompleteAdding(); }); var cons = new Thread(() => { foreach (var x in q.GetConsumingEnumerable()) Console.Write(x + " "); Console.WriteLine(); }); cons.Start(); prod.Start(); cons.Join(); prod.Join();
var ev = new ManualResetEvent(false); ThreadPool.QueueUserWorkItem(_ => ev.Set()); Console.WriteLine(ev.WaitOne()); var a = new AutoResetEvent(false); Console.WriteLine(a.WaitOne(30)); var cd = new CountdownEvent(2); Task.Run(() => cd.Signal()); Task.Run(() => cd.Signal()); cd.Wait(); Console.WriteLine("cd");
new Thread(() => Console.WriteLine("last")).Start(); Console.WriteLine("main end");`, 'a.cs');
await T('deadlock', `var a = new AutoResetEvent(false);\nConsole.WriteLine("w");\na.WaitOne();`, 'a.cs');
await T('thread exception', `var t = new Thread(() => {\n  int z = 0;\n  Console.WriteLine(1 / z);\n});\nt.Start();\nt.Join();\nConsole.WriteLine("no");`, 'a.cs');
await T('exit', `try {\n  try { Console.WriteLine("a"); Environment.Exit(4); } catch (Exception e) { Console.WriteLine("no " + e.Message); }\n} catch { Console.WriteLine("no"); }\nConsole.WriteLine("no");`, 'a.cs');
await T('stack overflow', { 'a.cs': `Console.WriteLine("start");\nConsole.WriteLine(Deep(8000));\nConsole.WriteLine(R(0));\nint Deep(int n) => n == 0 ? 0 : Deep(n - 1) + 1;\nstatic int R(int n) {\n  return R(n + 1) + 1;\n}` }, 'a.cs');
await T('after it', `Console.WriteLine("alive");`, 'a.cs');
await T('speed', `var t = System.Diagnostics.Stopwatch.StartNew(); static int Fib(int n) => n < 2 ? n : Fib(n - 1) + Fib(n - 2); Console.WriteLine(Fib(32) + " " + t.ElapsedMilliseconds); t.Restart(); long s = 0; for (int i = 0; i < 30000000; i++) s += i % 7; Console.WriteLine(s + " " + t.ElapsedMilliseconds); t.Restart();
var d = new Dictionary<int, int>(); for (int i = 0; i < 300000; i++) d[i] = i; Console.WriteLine(d.Count + " " + t.ElapsedMilliseconds); t.Restart(); var r = new Random(1); var l = Enumerable.Range(0, 300000).Select(_ => r.Next()).ToList(); l.Sort(); Console.WriteLine(l[0] + " " + t.ElapsedMilliseconds); for (int i = 0; i < 20000; i++) if (i % 5000 == 0) Console.WriteLine(i); else Console.Write("");`, 'a.cs');
await T('check', `int x = 1;`, 'a.cs', { check: true });
await T('interactive', {}, '', { repl: true }, '', ['int a =', '5;', 'a * 2', 'int F(int x)', '{ return x + a; }', 'F(1)', 'new[] {1,2,3}.Select(x => x * a)', '"ciao"', 'foo', 'throw new Exception("x");', 'Console.WriteLine("w");', 'await Task.Delay(1); ', 'record P(int X);', 'new P(3)', 'using System.Text;', 'exit']);
await T('new', {}, '', { mode: 'new', files: ['Program.cs', 'App.csproj'] });
await T('nothing here', {}, '');
await close(); process.exit(0);
