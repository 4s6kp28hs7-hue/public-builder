// A value as it would be written in C#, for the debugger and the interactive mode
using System; using System.Collections; using System.Collections.Generic; using System.Globalization; using System.Linq; using System.Reflection; using System.Runtime.CompilerServices; using System.Text; using System.Threading.Tasks;
namespace IdleCS;

static class Show {
    const int Longest = 600;
    internal static string Of(object v) { var s = new StringBuilder(); try { Put(s, v, 0, []); } catch (Exception e) when (e is not Host.ExitException) { s.Append("(" + e.GetType().Name + ")"); } if (s.Length > Longest) { s.Length = Longest; s.Append('…'); } return s.ToString(); }
    static string Quote(string t) => "\"" + (t.Length > Longest ? t[..Longest] + "…" : t).Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\n", "\\n").Replace("\r", "\\r").Replace("\t", "\\t").Replace("\0", "\\0") + "\"";

    static void Put(StringBuilder s, object v, int deep, List<object> above) {
        if (s.Length > Longest) return;
        switch (v) {
            case null: s.Append("null"); return;
            case string t: s.Append(Quote(t)); return;
            case StringBuilder t: s.Append(Quote(t.ToString())); return;
            case Raw r: s.Append(r.text); return;
            case char c: s.Append('\'').Append(c switch { '\'' => "\\'", '\n' => "\\n", '\r' => "\\r", '\t' => "\\t", '\0' => "\\0", '\\' => "\\\\", _ => c.ToString() }).Append('\''); return;
            case bool b: s.Append(b ? "true" : "false"); return;
            case double or float or decimal: { var t = ((IFormattable)v).ToString(null, CultureInfo.InvariantCulture); s.Append(t); if (v is double or float && t.All(c => char.IsDigit(c) || c == '-')) s.Append(".0"); return; }
            case Enum e: s.Append(e.ToString().Contains(',') || char.IsDigit(e.ToString()[0]) || e.ToString()[0] == '-' ? $"({Type(e.GetType())}){e}" : Type(e.GetType()) + "." + e); return;
            case Type t: s.Append("typeof(" + Type(t) + ")"); return;
            case Delegate d: s.Append(Type(d.GetType())); return;
            case Exception x: s.Append(Type(x.GetType())).Append(": ").Append(Quote(x.Message)); return;
            case Task k: s.Append(Type(k.GetType())).Append(" (").Append(k.Status).Append(')'); return;
        }
        var type = v.GetType();
        if (type.IsPrimitive || v is DateTime or DateTimeOffset or TimeSpan or DateOnly or TimeOnly or Guid or Version or Uri or System.Numerics.BigInteger or System.Numerics.Complex or IFormattable) {
            s.Append(v is IFormattable f ? f.ToString(null, CultureInfo.InvariantCulture) : v.ToString()); return;
        }
        if (type.IsPointer || deep > 5) { s.Append('…'); return; }
        if (!type.IsValueType) { if (above.Any(a => ReferenceEquals(a, v))) { s.Append(Type(type)).Append(" {…}"); return; } }
        above.Add(v);
        try {
            if (v is ITuple u) { s.Append('('); for (int i = 0; i < u.Length; i++) { if (i > 0) s.Append(", "); Put(s, u[i], deep + 1, above); } s.Append(')'); return; }
            if (v is IDictionary m) { s.Append('{'); bool any = false; foreach (DictionaryEntry e in m) { if (any) s.Append(", "); any = true; Put(s, e.Key, deep + 1, above); s.Append(": "); Put(s, e.Value, deep + 1, above); if (s.Length > Longest) break; } s.Append('}'); return; }
            if (v is Array { Rank: > 1 } g) { s.Append(Type(type.GetElementType())).Append('[').Append(string.Join(", ", Enumerable.Range(0, g.Rank).Select(g.GetLength))).Append("] "); Items(s, g, deep, above); return; }
            // lists, sets, queues… (not what is worked out while it's read, like the queries of LINQ)
            if (v is ICollection || type.GetInterfaces().Any(i => i.IsGenericType && i.GetGenericTypeDefinition() == typeof(IReadOnlyCollection<>)) && type.Assembly != D.Assembly) { Items(s, (IEnumerable)v, deep, above); return; }
            if (v is KeyValue) return;
            if (type.IsGenericType && type.GetGenericTypeDefinition() == typeof(KeyValuePair<,>)) { s.Append('['); Put(s, type.GetProperty("Key").GetValue(v), deep + 1, above); s.Append(", "); Put(s, type.GetProperty("Value").GetValue(v), deep + 1, above); s.Append(']'); return; }
            if (type.Assembly != D.Assembly && !type.Name.StartsWith("<>f__Anonymous")) { var t = v is IEnumerable ? Type(type) : v.ToString(); s.Append(t == type.ToString() ? Type(type) : t); return; }
            bool anonymous = type.Name.StartsWith("<>f__Anonymous");
            s.Append(anonymous ? "{" : Type(type) + " {");
            bool some = false;
            foreach (var (name, x) in Fields(v)) { s.Append(some ? ", " : " ").Append(name).Append(" = "); some = true; Put(s, x, deep + 1, above); if (s.Length > Longest) break; }
            s.Append(some ? " }" : "}");
        } finally { above.RemoveAt(above.Count - 1); }
    }
    sealed class KeyValue { }
    internal sealed record Raw(string text);
    static void Items(StringBuilder s, IEnumerable l, int deep, List<object> above) { s.Append('['); bool any = false; foreach (var x in l) { if (any) s.Append(", "); any = true; Put(s, x, deep + 1, above); if (s.Length > Longest) break; } s.Append(']'); }

    // the fields of an object, with the names of the source: <Name>k__BackingField → Name, <Name>i__Field → Name, <name>P → name
    internal static string Clean(string n) => n.Length > 1 && n[0] == '<' && n.IndexOf('>') is > 1 and var i ? n[1..i] : n;
    internal static IEnumerable<(string, object)> Fields(object v) {
        var seen = new HashSet<string>(); var l = new List<(string, object)>();
        for (var t = v.GetType(); t != null && t != typeof(object) && t != typeof(ValueType); t = t.BaseType) {
            int at = 0;
            if (t.Assembly != D.Assembly && !t.Name.StartsWith("<>f__Anonymous")) break;
            foreach (var f in t.GetFields(BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly)) {
                if (f.FieldType.IsPointer || f.Name.StartsWith("<>")) continue;
                var n = Clean(f.Name);
                if (seen.Add(n)) l.Insert(at++, (n, f.GetValue(v)));
            }
        }
        return l;
    }
    static readonly Dictionary<Type, string> Short = new() { [typeof(int)] = "int", [typeof(string)] = "string", [typeof(bool)] = "bool", [typeof(double)] = "double", [typeof(float)] = "float", [typeof(long)] = "long", [typeof(short)] = "short", [typeof(byte)] = "byte", [typeof(char)] = "char", [typeof(decimal)] = "decimal",
        [typeof(object)] = "object", [typeof(uint)] = "uint", [typeof(ulong)] = "ulong", [typeof(ushort)] = "ushort", [typeof(sbyte)] = "sbyte", [typeof(void)] = "void", [typeof(nint)] = "nint", [typeof(nuint)] = "nuint" };
    internal static string Type(Type t) {
        if (Short.TryGetValue(t, out var s)) return s;
        if (t.IsArray) return Type(t.GetElementType()) + "[" + new string(',', t.GetArrayRank() - 1) + "]";
        if (Nullable.GetUnderlyingType(t) is { } u) return Type(u) + "?";
        if (t.Name.StartsWith("<>f__Anonymous")) return "(anonymous)";
        if (t.IsGenericType) {
            var a = t.GetGenericArguments();
            if (t.Name.StartsWith("ValueTuple`")) return "(" + string.Join(", ", a.Select(Type)) + ")";
            var n = t.Name; var i = n.IndexOf('`');
            return i < 0 ? n : n[..i] + "<" + string.Join(", ", a.TakeLast(int.Parse(n[(i + 1)..])).Select(Type)) + ">";
        }
        return t.Name;
    }
}
