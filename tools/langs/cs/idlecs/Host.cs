// C# for Idle Pro: this library runs inside .NET in the browser (cs.part.js starts it). It compiles the program with Roslyn,
// runs it in the same .NET, and feeds the debugger of host.js. Host: the files, the console, the start and the end of a program.
using System; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.Linq; using System.Reflection; using System.Runtime.InteropServices.JavaScript;
using System.Text; using System.Text.Json; using System.Threading;
namespace IdleCS;

public static partial class Host {
    // --- the page
    [JSImport("out", "idle")] internal static partial void PageOut(int kind, string text);          // 1 output, 2 errors, 3 a line of the app
    [JSImport("ask", "idle")] internal static partial string PageAsk();                             // a line of input; null = the end
    [JSImport("chan", "idle")] internal static partial string Chan(string message);                 // the debugger: see host.head.js
    [JSImport("read", "idle")] internal static partial byte[] PageRead(string path);
    [JSImport("write", "idle")] internal static partial void PageWrite(string path, byte[] data);
    [JSImport("remove", "idle")] internal static partial void PageRemove(string path);

    // --- the console: what is written goes to the page in big pieces
    // (it is in memory that the page can read, because a stack overflow stops .NET at once: the last lines aren't lost)
    const int Room = 16384;
    static unsafe readonly int* pending = (int*)System.Runtime.InteropServices.NativeMemory.AllocZeroed(8 + Room * 2);     // length, kind, text
    static long pendingSince;
    [JSExport] public static unsafe int Pending() => (int)pending;
    internal static unsafe void Write(int kind, ReadOnlySpan<char> s) {
        if (pending[0] > 0 && (pending[1] != kind || pending[0] + s.Length > Room)) Flush();
        if (s.Length > Room) { PageOut(kind, s.ToString()); return; }
        if (pending[0] == 0) pendingSince = Environment.TickCount64;
        pending[1] = kind;
        s.CopyTo(new Span<char>((char*)(pending + 2) + pending[0], s.Length));
        pending[0] += s.Length;
        if (Environment.TickCount64 - pendingSince > 50) Flush();
    }
    internal static unsafe void Flush() { if (pending[0] == 0) return; var s = new string((char*)(pending + 2), 0, pending[0]); pending[0] = 0; PageOut(pending[1], s); }
    sealed class Writer(int kind) : TextWriter {
        public override Encoding Encoding => Encoding.UTF8;
        public override void Write(char c) => Host.Write(kind, new ReadOnlySpan<char>(in c));
        public override void Write(string s) { if (s != null) Host.Write(kind, s); }
        public override void Write(char[] b, int i, int n) => Host.Write(kind, b.AsSpan(i, n));
        public override void Write(ReadOnlySpan<char> b) => Host.Write(kind, b);
        public override void WriteLine(string s) { if (s != null) Host.Write(kind, s); Host.Write(kind, "\n"); }
        public override void WriteLine() => Host.Write(kind, "\n");
        public override void Flush() => Host.Flush();
    }
    static unsafe void Clear() => pending[0] = 0;
    static string line; static int at; static bool ended;
    static bool More() {
        if (line != null && at < line.Length) return true;
        if (ended) return false;
        Flush();
        line = PageAsk(); at = 0;
        if (line == null) { ended = true; return false; }
        line += "\n";
        return true;
    }
    sealed class Reader : TextReader {
        public override int Peek() => More() ? line[at] : -1;
        public override int Read() => More() ? line[at++] : -1;
        public override int Read(char[] b, int i, int n) { if (n == 0 || !More()) return 0; int k = Math.Min(n, line.Length - at); line.CopyTo(at, b, i, k); at += k; return k; }
        public override string ReadLine() { if (!More()) return null; var s = line[at..^1]; at = line.Length; return s; }
        public override string ReadToEnd() { var s = new StringBuilder(); while (More()) { s.Append(line, at, line.Length - at); at = line.Length; } return s.ToString(); }
    }
    sealed class ByteStream(int kind) : Stream {          // Console.OpenStandardInput() and the others
        byte[] left = []; int from; readonly Decoder dec = Encoding.UTF8.GetDecoder();
        public override bool CanRead => kind == 0; public override bool CanWrite => kind != 0; public override bool CanSeek => false;
        public override long Length => throw new NotSupportedException(); public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() => Host.Flush(); public override long Seek(long o, SeekOrigin w) => throw new NotSupportedException(); public override void SetLength(long v) => throw new NotSupportedException();
        public override int Read(byte[] b, int i, int n) {
            if (from == left.Length) { if (!More()) return 0; left = Encoding.UTF8.GetBytes(line[at..]); from = 0; at = line.Length; }
            int k = Math.Min(n, left.Length - from); Array.Copy(left, from, b, i, k); from += k; return k;
        }
        public override void Write(byte[] b, int i, int n) { var c = new char[Encoding.UTF8.GetMaxCharCount(n)]; int k = dec.GetChars(b, i, n, c, 0); Host.Write(kind, c.AsSpan(0, k)); }
    }
    static ConsoleKeyInfo Key(bool intercept) {
        if (!More()) return new ConsoleKeyInfo('\r', ConsoleKey.Enter, false, false, false);
        char c = line[at++];
        if (c != '\n' && at == line.Length - 1) at++;          // one key and Enter: the Enter isn't another key
        if (c == '\n') return new ConsoleKeyInfo('\r', ConsoleKey.Enter, false, false, false);
        char u = char.ToUpperInvariant(c);
        var k = u is >= 'A' and <= 'Z' or >= '0' and <= '9' ? (ConsoleKey)u : c == ' ' ? ConsoleKey.Spacebar : c == '\u001b' ? ConsoleKey.Escape : c == '+' ? ConsoleKey.OemPlus : c == '-' ? ConsoleKey.OemMinus : ConsoleKey.None;
        return new ConsoleKeyInfo(c, k, char.IsUpper(c), false, false);
    }
    static void Set(string hook, Delegate d) => typeof(object).Assembly.GetType("System.IdleHooks").GetField(hook).SetValue(null, d);
    static FieldInfo exiting;
    internal static bool Exiting { get => (bool)(exiting ??= typeof(object).Assembly.GetType("System.IdleHooks").GetField("Exiting")).GetValue(null); set => exiting.SetValue(null, value); }
    internal sealed class ExitException : Exception { public override string Message => "the program is closing"; }
    internal static int exitCode;
    internal static void Exit(int code) { exitCode = code; Exiting = true; throw new ExitException(); }

    static bool ready;
    static void Start() {
        if (ready) return;
        ready = true;
        exiting = typeof(object).Assembly.GetType("System.IdleHooks").GetField("Exiting");
        Set("Exit", (Action<int>)Exit);
        Set("ConsoleKey", (Func<bool, object>)(b => Key(b)));
        Set("ConsoleClear", (Action<object>)(_ => { }));
        Set("ConsoleIn", (Func<Stream>)(() => new ByteStream(0)));
        Set("ConsoleOut", (Func<Stream>)(() => new ByteStream(1)));
        Set("ConsoleError", (Func<Stream>)(() => new ByteStream(2)));
        Set("FrameFile", (Func<StackFrame, string>)(f => Trace.Place(f).file));
        Set("FrameLine", (Func<StackFrame, int>)(f => Trace.Place(f).line));
        Threads.Start(Set);
        AppDomain.CurrentDomain.AssemblyResolve += (_, e) => Compiler.Loaded(new AssemblyName(e.Name).Name);
    }

    // --- the files: a copy of the folder in the memory of .NET, and what changed goes back at the end
    const string Root = "/w";
    static readonly DateTime Old = new(2001, 1, 1, 0, 0, 0, DateTimeKind.Utc);
    static readonly HashSet<string> had = [];
    static void FilesIn(string[] names, string dir) {
        Directory.SetCurrentDirectory("/");
        if (Directory.Exists(Root)) Directory.Delete(Root, true);
        had.Clear();
        Directory.CreateDirectory(Path.Combine(Root, dir));
        foreach (var n in names) {
            var p = Path.Combine(Root, n);
            if (n.EndsWith('/')) { Directory.CreateDirectory(p); continue; }
            Directory.CreateDirectory(Path.GetDirectoryName(p));
            File.WriteAllBytes(p, PageRead(n));
            File.SetLastWriteTimeUtc(p, Old);
            had.Add(n);
        }
        Directory.SetCurrentDirectory(Path.Combine(Root, dir));
    }
    static void FilesOut() {
        if (!Directory.Exists(Root)) return;
        var left = new HashSet<string>(had);
        foreach (var p in Directory.EnumerateFiles(Root, "*", SearchOption.AllDirectories)) {
            var n = p[(Root.Length + 1)..];
            if (left.Remove(n) && File.GetLastWriteTimeUtc(p) == Old) continue;
            try { PageWrite(n, File.ReadAllBytes(p)); } catch (IOException) { }
        }
        foreach (var n in left) PageRemove(n);
    }

    internal static void Info(string s) { Flush(); PageOut(3, s); }
    internal static string Js(object o) => JsonSerializer.Serialize(o, Json);
    internal static readonly JsonSerializerOptions Json = new() { Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    internal static void Error(string file, int line, string message) { Flush(); Chan("E" + Js(new object[] { file, line, message })); }

    // o: {files: {path: text} of the .cs and .csproj, all: [every path], dir, file, args, debug, check, repl}
    [JSExport] public static int Run(string json) {
        try { return Go(json); } catch (Exception e) { Write(2, "Something went wrong in Idle Pro: " + e + "\n"); Flush(); Exiting = false; return 0; }
    }
    static int Go(string json) {
        Start();
        var o = JsonDocument.Parse(json).RootElement;
        string S(string k) => o.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : "";
        bool B(string k) => o.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.True;
        string dir = S("dir");
        var args = o.GetProperty("args").EnumerateArray().Select(a => a.GetString()).ToArray();
        exitCode = 0; Environment.ExitCode = 0; Exiting = false; line = null; ended = false; Clear();
        Thread.CurrentThread.CurrentCulture = Thread.CurrentThread.CurrentUICulture = System.Globalization.CultureInfo.InvariantCulture;
        Program p = null;
        if (!B("repl")) {
            var files = o.GetProperty("files").EnumerateObject().ToDictionary(f => f.Name, f => f.Value.GetString());
            p = Compiler.Make(files, S("file"), dir, B("debug"));
            if (p == null) { Flush(); return 1; }
            if (B("check")) { Flush(); return 0; }
        }
        FilesIn(o.GetProperty("all").EnumerateArray().Select(a => a.GetString()).ToArray(), dir);
        Console.SetOut(new Writer(1)); Console.SetError(new Writer(2)); Console.SetIn(new Reader());
        Threads.Reset();
        D.Reset(p, B("debug"));
        try {
            if (p == null) Repl.Run();
            else {
                var m = p.assembly.EntryPoint;
                var r = m.Invoke(null, BindingFlags.DoNotWrapExceptions, null, m.GetParameters().Length == 0 ? null : [args], null);
                exitCode = r is int n ? n : Environment.ExitCode;
                Threads.Finish();
            }
        } catch (Exception e) when (Exiting || Trace.IsExit(e)) {
        } catch (Exception e) { D.Off(); Trace.Report(e); exitCode = 134; }
        D.Off();
        Exiting = false;
        Threads.Reset();
        Flush();
        try { FilesOut(); } catch (Exception e) { Info("The files couldn't be saved: " + e.Message); }
        return exitCode;
    }
}
