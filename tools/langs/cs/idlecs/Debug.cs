// The debugger, second part: what the calls written by Instrument do. The messages are the ones of host.head.js
using System; using System.Collections.Generic; using System.IO; using System.Linq; using System.Reflection; using System.Runtime.CompilerServices; using System.Text; using System.Threading;
namespace IdleCS;

public static unsafe class D {
    struct Frame { public long sp; public int stop; }
    static bool on, busy, fast; static long raw; static bool[] want = []; static int here;
    static Frame[] stack = new Frame[256]; static int n;
    static Stop[] stops = []; internal static Program program;
    internal static Assembly Assembly => program?.assembly;
    static readonly HashSet<Type> seen = [];

    internal static void Reset(Program p, bool debug) {
        program = p; n = 0; busy = false; fast = false; seen.Clear(); Eval.Reset();
        stops = p?.debug?.stops.ToArray() ?? []; want = new bool[stops.Length];
        on = debug && stops.Length > 0;
    }
    internal static void Off() { on = false; fast = false; }

    // the frame of the caller is known by the address of its variable __f: deeper calls have higher addresses
    [MethodImpl(MethodImplOptions.NoInlining)] public static bool At(ref int f, int id) => on && Go((long)Unsafe.AsPointer(ref f), id);
    [MethodImpl(MethodImplOptions.NoInlining)] public static bool Co(int id) { int f = 0; return on && Go((long)&f, id, true); }
    static bool Go(long sp, int id, bool moves = false) {
        if (busy) return false;
        if (Host.Exiting) throw new Host.ExitException();
        int k = n, before = -1, f = stops[id].func;
        // an async method that goes on after an await is called by the thread pool, higher up: its place is where it was
        if (moves && (id == 0 || stops[id - 1].func == f)) for (int j = n - 1; j >= 0; j--) if (stops[stack[j].stop].func == f) { k = j + 1; sp = stack[j].sp; break; }
        while (k > 0 && stack[k - 1].sp > sp) k--;
        if (k > 0 && stack[k - 1].sp == sp) { before = stack[k - 1].stop; stack[k - 1].stop = id; }
        else {
            // a function that has ended at about the same height
            if (k == stack.Length) Array.Resize(ref stack, k * 2);
            stack[k++] = new Frame { sp = sp, stop = id };
        }
        n = k; here = id;
        if (fast && !want[id] && sp > raw) return false;
        // the other statements of a line that was already told
        return before < 0 || before >= id || stops[before].line != stops[id].line || stops[before].func != f;
    }

    public static void Put<T>(ref T v, object[] a, int i) => v = (T)a[i];
    public static object Text(string s) => new Show.Raw(s);
    public static bool See(object[] v) { Stop(v); return false; }

    public static object[] Stop(object[] v) {
        busy = true; fast = false;
        bool changed = false;
        try {
            var s = stops[here];
            Host.Flush();
            var r = Host.Chan("L" + Snapshot(s, v));
            for (;;) {
                if (r.StartsWith("eval:")) {
                    var (text, bad) = Eval.Run(r[5..], s, v, out bool some);
                    changed |= some;
                    Host.Flush();
                    r = Host.Chan("V[" + Host.Js(text) + "," + (bad ? "true,null]" : "false," + Snapshot(s, v) + "]"));
                    continue;
                }
                if (r == "stop") { on = false; Host.Exit(0); }
                if (r.StartsWith("fast:")) {
                    var p = r.Split('\t'); raw = long.Parse(p[1]); fast = true; Array.Clear(want);
                    for (int i = 2; i + 1 < p.Length; i += 2) { var lines = p[i + 1].Split(',').Select(int.Parse).ToHashSet(); foreach (var x in stops) if (x.file == p[i] && lines.Contains(x.line)) want[x.id] = true; }
                }
                return changed ? v : null;
            }
        } finally { busy = false; }
    }

    static string Snapshot(Stop s, object[] v) {
        var locals = new List<string[]>(); int k = 0;
        if (s.self) {
            var me = v[k++];
            locals.Add(["this", Show.Type(me.GetType()), Show.Of(me)]);
            foreach (var (name, x) in Show.Fields(me)) locals.Add(["this." + name, x == null ? "" : Show.Type(x.GetType()), Show.Of(x)]);
        }
        foreach (var x in s.vars) { var o = v[k++]; locals.Add([x.name, x.text ? x.type.Name : o == null ? x.type.ToMinimalDisplayString(s.model, s.node.SpanStart) : Show.Type(o.GetType()), Show.Of(o)]); }
        for (int i = 0; i < n; i++) if (stops[stack[i].stop].type is { } t && Eval.Find(t) is { } y) seen.Add(y);
        var frames = new List<object[]>();
        for (int i = n - 1; i >= 0 && frames.Count < 100; i--) { var x = stops[stack[i].stop]; frames.Add([x.name, x.line, x.file]); }
        return Host.Js(new Dictionary<string, object> { ["file"] = s.file, ["line"] = s.line, ["func"] = s.name, ["depth"] = n, ["raw"] = stack[n - 1].sp, ["locals"] = locals, ["globals"] = Statics(), ["stack"] = frames, ["thread"] = Thread.CurrentThread.ManagedThreadId });
    }
    // the static fields; a class with its own static constructor is left alone until the program uses it
    static List<string[]> Statics() {
        var l = new List<string[]>();
        foreach (var t in program.assembly.GetTypes()) {
            if (t.Name.StartsWith('<') || t.ContainsGenericParameters || t.IsEnum || !t.Attributes.HasFlag(TypeAttributes.BeforeFieldInit) && t.TypeInitializer != null && !seen.Contains(t)) continue;
            foreach (var f in t.GetFields(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly)) {
                if (f.Name.StartsWith("<>") || f.FieldType.IsPointer) continue;
                if (l.Count >= 60) return l;
                try { var x = f.GetValue(null); l.Add([(t.Name == "Program" ? "" : t.Name + ".") + Show.Clean(f.Name), x == null ? "" : Show.Type(x.GetType()), Show.Of(x)]); } catch (Exception e) when (e is not Host.ExitException) { }
            }
        }
        return l;
    }
}
