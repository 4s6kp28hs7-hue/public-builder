// The exceptions: the lines of the source, and the message of a program that stops
using System; using System.Collections.Generic; using System.Diagnostics; using System.Linq; using System.Reflection; using System.Reflection.Metadata; using System.Text;
namespace IdleCS;

static class Trace {
    internal static (string file, int line) Place(StackFrame f) {
        try {
            var m = f.GetMethod(); int off = f.GetILOffset();
            if (m == null || Compiler.Symbols(m.Module.Assembly) is not { } pdb) return (null, 0);
            var h = System.Reflection.Metadata.Ecma335.MetadataTokens.MethodDefinitionHandle(m.MetadataToken & 0xffffff);
            var d = pdb.GetMethodDebugInformation(h.ToDebugInformationHandle());
            SequencePoint? best = null;
            foreach (var s in d.GetSequencePoints()) { if (s.IsHidden) continue; if (best == null || s.Offset <= off) best = s; if (s.Offset > off) break; }
            if (best is not { } b) return (null, 0);
            return (pdb.GetString(pdb.GetDocument(b.Document).Name), b.StartLine);
        } catch { return (null, 0); }
    }
    internal static bool IsExit(Exception e) => e is Host.ExitException || e is AggregateException a && a.InnerExceptions.Any(IsExit) || e?.InnerException != null && IsExit(e.InnerException);

    // the frames of the program, without the ones of Idle Pro and of .NET that called it
    static string Frames(Exception e) {
        var l = (e.StackTrace ?? "").Split('\n').Where(x => x.Length > 0 && !x.Contains(" IdleCS.") && !x.Contains("System.Reflection.MethodBaseInvoker.") && !x.Contains("System.Reflection.RuntimeMethodInfo.")).ToList();
        return string.Join('\n', l.Count > 30 ? l.Take(25).Append($"   … {l.Count - 26} more").Append(l[^1]) : l);
    }
    internal static string Text(Exception e) {
        var s = new StringBuilder(e.GetType().FullName);
        if (!string.IsNullOrEmpty(e.Message)) s.Append(": ").Append(e.Message);
        if (e is ArgumentOutOfRangeException or ArgumentException) { }
        foreach (var i in e is AggregateException a ? a.InnerExceptions.ToArray() : e.InnerException != null ? [e.InnerException] : [])
            s.Append("\n ---> ").Append(Text(i)).Append("\n   --- End of inner exception stack trace ---");
        var f = Frames(e);
        if (f.Length > 0) s.Append('\n').Append(f);
        return s.ToString();
    }
    static (string, int)? First(Exception e) {
        foreach (var i in e is AggregateException a ? a.InnerExceptions.ToArray() : e is TypeInitializationException && e.InnerException != null ? [e.InnerException] : []) if (First(i) is { } r) return r;
        foreach (var f in new StackTrace(e, false).GetFrames()) if (Place(f) is (string file, int line) && file != null) return (file, line);
        return null;
    }
    internal static void Report(Exception e) {
        Host.Write(2, "Unhandled exception. " + Text(e) + "\n");
        Host.Flush();
        var x = e; while (x is AggregateException { InnerExceptions.Count: 1 } a) x = a.InnerExceptions[0];
        if (First(e) is var (file, line)) Host.Error(file, line, x.GetType().Name + ": " + x.Message.Split('\n')[0]);
    }
}
