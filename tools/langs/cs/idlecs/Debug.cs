// The debugger, second part: what the calls written by Instrument do. The messages are the ones of host.head.js
using System; using System.Collections.Generic; using System.IO; using System.Linq; using System.Reflection; using System.Runtime.CompilerServices; using System.Text; using System.Threading; using System.Threading.Tasks;
namespace IdleCS;

public static unsafe class D {
    // a call that is going on. The variable __f of every function is its frame (null until its first statement)
    public sealed class Frame { internal Frame parent, child; internal int depth, stop; internal bool kept, left; }
    static bool on, busy, fast; static int raw; static bool[] want = []; static int here;
    static Frame top = new() { kept = true };
    static Stop[] stops = []; internal static Program program;
    internal static Assembly Assembly => program?.assembly;
    static readonly HashSet<Type> seen = [];

    internal static void Reset(Program p, bool debug) {
        program = p; top = new() { kept = true }; busy = false; fast = false; seen.Clear(); Eval.Reset();
        stops = p?.debug?.stops.ToArray() ?? []; want = new bool[stops.Length];
        on = debug && stops.Length > 0;
    }
    internal static void Off() { on = false; fast = false; }

    // before a statement: At in the functions that run in one go, Co in the async ones and the iterators
    [MethodImpl(MethodImplOptions.NoInlining)] public static bool At(ref Frame f, int id) => on && !busy && Go(f ??= Enter(false), id);
    [MethodImpl(MethodImplOptions.NoInlining)] public static bool Co(ref Frame f, int id) => on && !busy && Go(f ??= Enter(true), id);
    // the frame of a call under this one is used again for the next, unless an async method or an iterator still has it above
    static Frame Enter(bool moves) {
        var up = top;
        if (moves) { for (var x = up; !x.kept; x = x.parent) x.kept = true; return new Frame { parent = up, depth = up.depth + 1, stop = -1, kept = true }; }
        var c = up.child;
        if (c == null || c.kept) up.child = c = new Frame { parent = up, depth = up.depth + 1 };
        c.stop = -1;
        return c;
    }
    static bool Go(Frame f, int id) {
        if (Host.Exiting) throw new Host.ExitException();
        // an iterator goes on under who asks for the next value
        if (f.left) { f.left = false; if (top != f) { f.parent = top; f.depth = top.depth + 1; for (var x = top; !x.kept; x = x.parent) x.kept = true; } }
        int before = f.stop;
        top = f; f.stop = id; here = id;
        if (fast && !want[id] && f.depth > raw) return false;
        // the other statements of a line that was already told
        return before < 0 || before >= id || stops[before].line != stops[id].line;
    }
    // the end of a function, also by an exception
    public static void Out(Frame f) { if (f != null && !busy) top = f.parent; }
    // yield return, and await with something that isn't ready: who called goes on
    public static void Leave(Frame f) { if (f != null && !busy) { top = f.parent; f.left = true; } }
    public static T Wait<T>(Frame f, T x) { if (f != null && !busy && x is not Task { IsCompleted: true }) top = f.parent; return x; }
    public static T Back<T>(Frame f, T x) { if (f != null && !busy) top = f; return x; }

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
                    var p = r.Split('\t'); raw = int.Parse(p[1]); fast = true; Array.Clear(want);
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
        for (var f = top; f.parent != null; f = f.parent) if (stops[f.stop].type is { } t && Eval.Find(t) is { } y) seen.Add(y);
        var frames = new List<object[]>();
        for (var f = top; f.parent != null && frames.Count < 100; f = f.parent) { var x = stops[f.stop]; frames.Add([x.name, x.line, x.file]); }
        return Host.Js(new Dictionary<string, object> { ["file"] = s.file, ["line"] = s.line, ["func"] = s.name, ["depth"] = top.depth, ["raw"] = top.depth, ["locals"] = locals, ["globals"] = Statics(), ["stack"] = frames, ["thread"] = Thread.CurrentThread.ManagedThreadId });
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
