// Which files make a program, Roslyn, and the messages of the compiler
using System; using System.Collections.Generic; using System.Collections.Immutable; using System.IO; using System.Linq; using System.Reflection; using System.Reflection.Metadata; using System.Runtime.InteropServices.JavaScript; using System.Text; using System.Xml.Linq;
using Microsoft.CodeAnalysis; using Microsoft.CodeAnalysis.CSharp; using Microsoft.CodeAnalysis.CSharp.Syntax; using Microsoft.CodeAnalysis.Emit; using Microsoft.CodeAnalysis.Text;
namespace IdleCS;

sealed class Program {
    public Assembly assembly; public CSharpCompilation compilation; public MetadataReference image; public Instrument debug;
}

static class Compiler {
    static readonly List<MetadataReference> refs = [];
    internal static MetadataReference own;                                       // this library, for the debugger
    static readonly Dictionary<string, Assembly> loaded = [];
    static readonly Dictionary<Assembly, MetadataReader> symbols = [];
    static string lastKey; static Program last;

    internal static Assembly Loaded(string name) => loaded.GetValueOrDefault(name);
    internal static MetadataReader Symbols(Assembly a) => symbols.GetValueOrDefault(a);
    internal static unsafe List<MetadataReference> References {
        get {
            if (refs.Count == 0)
                foreach (var n in Host.assemblies) {
                    var a = Assembly.Load(n);
                    if (a.TryGetRawMetadata(out byte* b, out int l)) {
                        var r = AssemblyMetadata.Create(ModuleMetadata.CreateFromMetadata((IntPtr)b, l)).GetReference(display: n);
                        if (n == "idlecs") own = r; else refs.Add(r);
                    }
                }
            return refs;
        }
    }

    // --- the project
    sealed record Options(bool Nullable = true, bool Implicit = true, bool Unsafe = true, LanguageVersion Version = LanguageVersion.Latest, string Main = null, bool Exact = false, string[] Usings = null, string Assembly = null);
    static readonly string[] Common = ["System", "System.Collections.Generic", "System.IO", "System.Linq", "System.Net.Http", "System.Threading", "System.Threading.Tasks"];
    static CSharpParseOptions Parse(Options o) => new CSharpParseOptions(o.Version, DocumentationMode.None, SourceCodeKind.Regular, ["DEBUG", "TRACE", "NET", "NET10_0", "NET8_0_OR_GREATER", "NET9_0_OR_GREATER", "NET10_0_OR_GREATER", "NETCOREAPP"]).WithFeatures([new("FileBasedProgram", "true")]);

    static bool Entry(SyntaxTree t) {
        var root = (CompilationUnitSyntax)t.GetRoot();
        if (root.Members.Any(m => m is GlobalStatementSyntax)) return true;
        return root.DescendantNodes(n => n is not BlockSyntax).OfType<MethodDeclarationSyntax>().Any(m => m.Identifier.Text == "Main" && m.Modifiers.Any(SyntaxKind.StaticKeyword));
    }
    static IEnumerable<string> Declared(SyntaxTree t) {
        foreach (var n in t.GetRoot().DescendantNodes(n => n is not BlockSyntax)) {
            if (n is BaseTypeDeclarationSyntax b) yield return b.Identifier.Text;
            else if (n is DelegateDeclarationSyntax d) yield return d.Identifier.Text;
            else if (n is MethodDeclarationSyntax m && m.ParameterList.Parameters.FirstOrDefault()?.Modifiers.Any(SyntaxKind.ThisKeyword) == true) yield return m.Identifier.Text;
            else if (n is ExtensionBlockDeclarationSyntax x) foreach (var y in x.Members) { if (y is MethodDeclarationSyntax z) yield return z.Identifier.Text; else if (y is PropertyDeclarationSyntax w) yield return w.Identifier.Text; }
        }
    }
    static string Folder(string f) => f.Contains('/') ? f[..f.LastIndexOf('/')] : "";
    static bool Under(string f, string d) => d == "" || f.StartsWith(d + "/");

    internal static Program Make(Dictionary<string, string> files, string file, string dir, bool debug) {
        string full = file == "" ? "" : dir == "" ? file : dir + "/" + file;
        string project = null;
        for (var d = file == "" ? dir : Folder(full); ; d = Folder(d)) {
            project = files.Keys.Where(f => f.EndsWith(".csproj") && Folder(f) == d).Order().FirstOrDefault();
            if (project != null || d == "") break;
        }
        var o = new Options(Nullable: false);
        bool Alone(string f) => f.EndsWith(".cs") && !f.Contains("/obj/") && !f.Contains("/bin/") && !f.StartsWith("obj/") && !f.StartsWith("bin/");
        List<string> list;
        if (project != null) {
            try { o = Project(files[project], o with { Nullable = false, Implicit = false }); }
            catch (System.Xml.XmlException e) { Fail(project, e.LineNumber, e.LinePosition, "MSB4025", e.Message); return null; }
            var home = Folder(project);
            var others = files.Keys.Where(f => f.EndsWith(".csproj") && Folder(f) != home && Under(Folder(f), home)).Select(Folder).ToList();
            list = files.Keys.Where(f => Alone(f) && Under(f, home) && !others.Any(x => Under(f, x))).ToList();
        } else {
            var home = file == "" ? dir : Folder(full);
            list = files.Keys.Where(f => Alone(f) && Under(f, home)).ToList();
            o = o with { Nullable = true };
        }
        list.Sort(StringComparer.Ordinal);
        var key = string.Join('\u0001', list.Select(f => f + "\u0002" + files[f])) + full + debug + o;
        if (key == lastKey) return last;
        var trees = list.ToDictionary(f => f, f => CSharpSyntaxTree.ParseText(SourceText.From(files[f], Encoding.UTF8), Parse(o), Short(f, dir)));
        // the file that starts
        if (full == "" || !trees.ContainsKey(full) || !Entry(trees[full])) {
            var entries = list.Where(f => Entry(trees[f])).ToList();
            var pick = entries.FirstOrDefault(f => Folder(f) == (full == "" ? dir : Folder(full))) ?? entries.FirstOrDefault();
            if (full != "" && trees.ContainsKey(full) && (entries.Count != 1 && project == null)) pick = full;
            if (pick == null) { if (full == "") { Host.Write(2, $"No C# program in {(dir == "" ? "the folder" : dir)}: a file with static void Main() or with statements at the top\n"); return null; } pick = full; }
            full = pick;
        }
        HashSet<string> use;
        if (project != null) {
            // two files with a Main in a project: the one that was run
            use = [.. list.Where(f => f == full || !(((CompilationUnitSyntax)trees[f].GetRoot()).Members.Any(m => m is GlobalStatementSyntax)))];
        } else {
            // the file, and the others of its folder with something it uses (another program with the same names isn't mixed in)
            var names = list.Where(f => f != full).ToDictionary(f => f, f => Declared(trees[f]).ToHashSet());
            use = [full]; var todo = new Queue<string>(use);
            var have = Declared(trees[full]).ToHashSet();
            while (todo.TryDequeue(out var f)) {
                var words = trees[f].GetRoot().DescendantTokens().Where(t => t.IsKind(SyntaxKind.IdentifierToken)).Select(t => t.ValueText).ToHashSet();
                foreach (var (g, d) in names.OrderBy(x => Folder(x.Key) == Folder(full) ? 0 : 1).ThenBy(x => Entry(trees[x.Key]) ? 1 : 0)) {
                    if (use.Contains(g) || ((CompilationUnitSyntax)trees[g].GetRoot()).Members.Any(m => m is GlobalStatementSyntax)) continue;
                    bool partial = trees[g].GetRoot().DescendantNodes().OfType<TypeDeclarationSyntax>().Any(t => t.Modifiers.Any(SyntaxKind.PartialKeyword) && have.Contains(t.Identifier.Text));
                    if (partial || d.Any(n => words.Contains(n) && !have.Contains(n))) { use.Add(g); have.UnionWith(d); todo.Enqueue(g); }
                }
            }
        }
        var sources = list.Where(use.Contains).Select(f => trees[f]).ToList();
        string main = o.Main;
        if (main == null && sources.Count(Entry) > 1 && !((CompilationUnitSyntax)trees[full].GetRoot()).Members.Any(m => m is GlobalStatementSyntax)) {
            var m = trees[full].GetRoot().DescendantNodes().OfType<MethodDeclarationSyntax>().First(x => x.Identifier.Text == "Main");
            main = string.Join('.', m.Ancestors().Select(a => a is TypeDeclarationSyntax t ? t.Identifier.Text : a is BaseNamespaceDeclarationSyntax n ? n.Name.ToString() : null).Where(a => a != null).Reverse());
        }
        if (o.Implicit || project == null) sources.Add(CSharpSyntaxTree.ParseText(string.Concat(Common.Concat(o.Usings ?? []).Select(u => $"global using global::{u};\n")), Parse(o), ".usings.cs", Encoding.UTF8));
        else if (o.Usings != null) sources.Add(CSharpSyntaxTree.ParseText(string.Concat(o.Usings.Select(u => $"global using global::{u};\n")), Parse(o), ".usings.cs", Encoding.UTF8));
        var c = CSharpCompilation.Create((o.Assembly ?? "app") + "_" + ++count, sources, References, new CSharpCompilationOptions(OutputKind.ConsoleApplication, mainTypeName: main, optimizationLevel: OptimizationLevel.Debug,
            allowUnsafe: o.Unsafe, concurrentBuild: false, nullableContextOptions: o.Nullable ? NullableContextOptions.Enable : NullableContextOptions.Disable).WithSpecificDiagnosticOptions([new("CS1701", ReportDiagnostic.Suppress), new("CS1702", ReportDiagnostic.Suppress)]));
        lastKey = null;
        Compile r = Emit(c);
        if (!Tell(r.diagnostics)) return null;
        var p = new Program { compilation = c };
        if (debug) {
            // the same program with the calls of the debugger; a call that the compiler doesn't like is left out
            var ins = new Instrument(c);
            var d = ins.Make();
            if (d is { } done) { r = done; p.debug = ins; }
            else Host.Info("The debugger can't follow this program: it runs without it.");
        } else if (sources.Any(t => t.GetText().ToString().Contains("Exit"))) {
            var ins = new Instrument(c) { onlyExit = true };
            if (ins.Make() is { } done) r = done;
        }
        Load(p, r, c.AssemblyName);
        lastKey = key; last = p;
        return p;
    }
    static int count;
    static string Short(string f, string dir) => f;

    internal readonly record struct Compile(byte[] pe, byte[] pdb, ImmutableArray<Diagnostic> diagnostics, bool good);
    internal static Compile Emit(CSharpCompilation c) {
        using var pe = new MemoryStream(); using var pdb = new MemoryStream();
        var r = c.Emit(pe, pdb, options: new EmitOptions(debugInformationFormat: DebugInformationFormat.PortablePdb));
        return new(pe.ToArray(), pdb.ToArray(), r.Diagnostics, r.Success);
    }
    internal static void Load(Program p, Compile r, string name) {
        p.assembly = Assembly.Load(r.pe);
        loaded[name] = p.assembly;
        p.image = MetadataReference.CreateFromImage(r.pe);
        symbols[p.assembly] = MetadataReaderProvider.FromPortablePdbImage([.. r.pdb]).GetMetadataReader();
    }

    static Options Project(string xml, Options o) {
        var x = XDocument.Parse(xml, LoadOptions.SetLineInfo);
        string P(string n) => x.Descendants().LastOrDefault(e => e.Name.LocalName == n)?.Value.Trim();
        bool Yes(string n) => P(n) is { } v && (v.Equals("enable", StringComparison.OrdinalIgnoreCase) || v.Equals("true", StringComparison.OrdinalIgnoreCase));
        foreach (var r in x.Descendants().Where(e => e.Name.LocalName == "PackageReference")) Host.Info($"The package {r.Attribute("Include")?.Value} can't be used: C# in Idle Pro has the libraries of .NET, not the ones of NuGet.");
        LanguageVersion v = LanguageVersion.Latest;
        if (P("LangVersion") is { } l && LanguageVersionFacts.TryParse(l, out var lv)) v = lv;
        return o with { Nullable = Yes("Nullable"), Implicit = Yes("ImplicitUsings"), Unsafe = Yes("AllowUnsafeBlocks"), Version = v, Main = string.IsNullOrEmpty(P("StartupObject")) ? null : P("StartupObject"),
            Assembly = P("AssemblyName"), Usings = [.. x.Descendants().Where(e => e.Name.LocalName == "Using" && e.Attribute("Include") != null).Select(e => e.Attribute("Include").Value)] };
    }

    static void Fail(string f, int line, int col, string id, string text) { Host.Write(2, $"{f}({line},{col}): error {id}: {text}\n"); Host.Error(f, line, text); }
    // the messages of the compiler, like dotnet build; false = there are errors. The first one is marked in the editor
    static bool Tell(ImmutableArray<Diagnostic> all) {
        bool good = true; int n = 0;
        foreach (var d in all.Where(d => d.Severity >= DiagnosticSeverity.Warning && !d.IsSuppressed).OrderBy(d => d.Severity == DiagnosticSeverity.Error ? 0 : 1).ThenBy(d => d.Location.SourceTree?.FilePath).ThenBy(d => d.Location.SourceSpan.Start)) {
            bool error = d.Severity == DiagnosticSeverity.Error;
            // the advice about null (CS8600…) would hide the real problems of a small program
            if (!error && (!good || d.Id.StartsWith("CS86") || d.Id.StartsWith("CS87") || d.Id.StartsWith("CS88") || d.Id is "CS8500")) continue;
            if (++n > 30) { Host.Write(2, "…\n"); break; }
            var p = d.Location.GetLineSpan();
            var at = d.Location.IsInSource ? $"{p.Path}({p.StartLinePosition.Line + 1},{p.StartLinePosition.Character + 1}): " : "";
            Host.Write(2, $"{at}{(error ? "error" : "warning")} {d.Id}: {d.GetMessage(System.Globalization.CultureInfo.InvariantCulture)}\n");
            if (error && good) { good = false; if (d.Location.IsInSource) Host.Error(p.Path, p.StartLinePosition.Line + 1, d.GetMessage(System.Globalization.CultureInfo.InvariantCulture)); else Host.Error("", 0, d.GetMessage()); }
        }
        return good;
    }
}

public static partial class Host {
    internal static string[] assemblies;
    [JSExport] public static int Dropped() => D.program?.debug?.Dropped ?? 0;          // for the tests: stops that the compiler refused
    [JSExport] public static void Libraries(string names) => assemblies = names.Split(' ');
}
