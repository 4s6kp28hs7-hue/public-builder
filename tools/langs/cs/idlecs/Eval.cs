// WATCH and the Debug Console: an expression is compiled as a small method that gets the variables of the stopped line.
// It sees private members too (the compiler and .NET are told not to check), and what it assigns goes back to the program.
using System; using System.Collections.Generic; using System.Linq; using System.Reflection; using System.Text;
using Microsoft.CodeAnalysis; using Microsoft.CodeAnalysis.CSharp; using Microsoft.CodeAnalysis.CSharp.Syntax;
namespace IdleCS;

public static class Eval {
    static readonly Dictionary<(string, int), (MethodInfo m, string error)> made = [];
    static readonly Dictionary<ISymbol, Type> types = new(SymbolEqualityComparer.Default);
    static int count; static object flags; static PropertyInfo flagsAt;
    internal static void Reset() { made.Clear(); types.Clear(); }

    internal static Type Find(INamedTypeSymbol t) {
        if (types.TryGetValue(t, out var r)) return r;
        var n = t.MetadataName; ISymbol c = t;
        while (c.ContainingType != null) { c = c.ContainingType; n = c.MetadataName + "+" + n; }
        for (var s = c.ContainingNamespace; s is { IsGlobalNamespace: false }; s = s.ContainingNamespace) n = s.MetadataName + "." + n;
        return types[t] = D.program.assembly.GetType(n);
    }
    internal static (string text, bool bad) Run(string source, Stop s, object[] v, out bool changed) {
        changed = false;
        source = source.Trim(); while (source.EndsWith(';')) source = source[..^1].TrimEnd();
        if (!made.TryGetValue((source, s.id), out var e)) made[(source, s.id)] = e = Make(source, s);
        if (e.m == null) return (e.error, true);
        try {
            var before = (object[])v.Clone();
            var r = e.m.Invoke(null, BindingFlags.DoNotWrapExceptions, null, [v], null);
            for (int i = 0; i < v.Length; i++) changed |= !Equals(before[i], v[i]) || !ReferenceEquals(before[i], v[i]) && !(v[i] is ValueType);
            return (r is Nothing ? "" : Show.Of(r), false);
        } catch (Exception x) when (x is not Host.ExitException) { return (x.GetType().Name + ": " + x.Message.Split('\n')[0], true); }
    }
    public sealed class Nothing { public static readonly Nothing It = new(); }

    static (MethodInfo, string) Make(string source, Stop s) {
        var root = (CompilationUnitSyntax)s.node.SyntaxTree.GetRoot();
        var space = s.node.Ancestors().OfType<BaseNamespaceDeclarationSyntax>().Select(n => n.Name.ToString()).Reverse().ToList();
        var uses = string.Concat(root.Usings.Where(u => u.GlobalKeyword.RawKind == 0).Select(u => u.ToString() + "\n"));
        var inner = string.Concat(s.node.Ancestors().OfType<BaseNamespaceDeclarationSyntax>().SelectMany(n => n.Usings).Select(u => u.ToString() + "\n"));
        var o = new StringBuilder(); var back = new StringBuilder(); int k = 0;
        if (s.self) o.Append($"{Name(s.type, s)} __this=({Name(s.type, s)})__v[{k++}];");
        foreach (var x in s.vars) {
            var t = x.text ? "string" : Name(x.type, s);
            o.Append(x.text ? $"string {x.name}=__v[{k}].ToString();" : $"{t} {x.name}=({t})__v[{k}];");
            if (x.writable) back.Append($"__v[{k}]={x.name};");
            k++;
        }
        var helpers = new StringBuilder();
        string first = null;
        // as an expression with a value, then as something that gives none
        for (int turn = 0; turn < 2; turn++) {
            SyntaxNode tree = turn == 0 ? SyntaxFactory.ParseExpression(source) : SyntaxFactory.ParseStatement(source + ";");
            var broken = tree.GetDiagnostics().FirstOrDefault(d => d.Severity == DiagnosticSeverity.Error);
            if (turn == 0 && (broken != null || tree.FullSpan.Length < source.Length)) { first = broken?.GetMessage() ?? "This isn't an expression"; continue; }
            if (broken != null) return (null, first ?? broken.GetMessage());
            helpers.Clear();
            var text = new Members(s, helpers).Visit(tree).ToFullString();
            var code = uses + $"[assembly: System.Runtime.CompilerServices.IgnoresAccessChecksTo(\"{D.program.assembly.GetName().Name}\")]\n"
                + "namespace System.Runtime.CompilerServices { [AttributeUsage(AttributeTargets.Assembly, AllowMultiple = true)] sealed class IgnoresAccessChecksToAttribute : Attribute { public IgnoresAccessChecksToAttribute(string n) { } } }\n"
                + string.Concat(space.Select(n => $"namespace {n} {{")) + inner
                + $"static class __IdleEval {{ {helpers} public static object Run(object[] __v) {{ {o} object __r=global::IdleCS.Eval.Nothing.It; " + (turn == 0 ? $"__r=(object)({text}\n);" : text) + $" {back} return __r; }} }}" + string.Concat(space.Select(_ => "}"));
            var name = "eval_" + ++count + "_" + Environment.TickCount;
            var c = CSharpCompilation.Create(name, [CSharpSyntaxTree.ParseText(code, (CSharpParseOptions)root.SyntaxTree.Options), .. D.program.compilation.SyntaxTrees.Where(t => t.FilePath == ".usings.cs")],
                Compiler.References.Append(D.program.image).Append(Compiler.own), Free(new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary, concurrentBuild: false, allowUnsafe: true, metadataImportOptions: MetadataImportOptions.All)));
            var r = Compiler.Emit(c);
            if (r.good) {
                var p = new Program(); Compiler.Load(p, r, name);
                return (p.assembly.GetTypes().Single(t => t.Name == "__IdleEval").GetMethod("Run"), null);
            }
            var d1 = r.diagnostics.First(d => d.Severity == DiagnosticSeverity.Error);
            // a method that gives nothing back can't be a value: again as a statement
            if (turn == 0 && d1.Id is "CS0030" or "CS0201" && turn == 0) { first = d1.GetMessage(System.Globalization.CultureInfo.InvariantCulture); continue; }
            return (null, turn == 1 && first != null && d1.Id == "CS0201" ? first : d1.GetMessage(System.Globalization.CultureInfo.InvariantCulture).Replace("__this.", "").Replace("__IdleEval", "the program"));
        }
        return (null, first);
    }
    static CSharpCompilationOptions Free(CSharpCompilationOptions o) {
        flagsAt ??= typeof(CSharpCompilationOptions).GetProperty("TopLevelBinderFlags", BindingFlags.Instance | BindingFlags.NonPublic);
        flags ??= Enum.Parse(flagsAt.PropertyType, "IgnoreAccessibility");
        flagsAt.SetValue(o, flags);
        return o;
    }
    // a type as it can be written; the ones without a name (anonymous, T) are looked at while running
    static string Name(ITypeSymbol t, Stop s) => Nameless(t) ? "dynamic" : t.WithNullableAnnotation(NullableAnnotation.None).ToDisplayString(SymbolDisplayFormat.FullyQualifiedFormat);
    static bool Nameless(ITypeSymbol t) => t is ITypeParameterSymbol || t.IsAnonymousType || t is IArrayTypeSymbol a && Nameless(a.ElementType) || t is INamedTypeSymbol n && (n.TypeArguments.Any(Nameless) || n.ContainingType != null && Nameless(n.ContainingType));

    // age → __this.age, Count → Dog.Count, Fib(3) → the local function of the program
    sealed class Members(Stop s, StringBuilder helpers) : CSharpSyntaxRewriter {
        readonly HashSet<string> done = [];
        public override SyntaxNode VisitThisExpression(ThisExpressionSyntax n) => s.self ? SyntaxFactory.IdentifierName("__this").WithTriviaFrom(n) : n;
        public override SyntaxNode VisitGenericName(GenericNameSyntax n) { var r = (GenericNameSyntax)base.VisitGenericName(n); return Mine(n, n.Identifier.ValueText) is { } p ? SyntaxFactory.ParseExpression(p + r) : r; }
        // an.A with an anonymous type, and the parameters of class Dog(string name): read while running
        static SyntaxNode Read(string from, string name, ITypeSymbol t, Stop s, SyntaxNode n) => SyntaxFactory.ParseExpression($"(({Name(t, s)})global::IdleCS.Eval.Get({from},\"{name}\"))").WithTriviaFrom(n);
        public override SyntaxNode VisitMemberAccessExpression(MemberAccessExpressionSyntax n) =>
            n.Expression is IdentifierNameSyntax i && s.vars.FirstOrDefault(v => v.name.TrimStart('@') == i.Identifier.ValueText) is { type.IsAnonymousType: true } v && v.type.GetMembers(n.Name.Identifier.ValueText).OfType<IPropertySymbol>().FirstOrDefault() is { } p
                ? Read(v.name, p.Name, p.Type, s, n) : base.VisitMemberAccessExpression(n);
        IParameterSymbol Primary(IdentifierNameSyntax n) => !s.self || n.Parent is MemberAccessExpressionSyntax m && m.Name == n || s.vars.Any(v => v.name.TrimStart('@') == n.Identifier.ValueText) ? null
            : s.type.InstanceConstructors.Where(c => c.DeclaringSyntaxReferences.FirstOrDefault()?.GetSyntax() is TypeDeclarationSyntax).SelectMany(c => c.Parameters).FirstOrDefault(p => p.Name == n.Identifier.ValueText);
        public override SyntaxNode VisitIdentifierName(IdentifierNameSyntax n) => Primary(n) is { } q && s.type.GetMembers(q.Name).IsEmpty ? Read("__this", q.Name, q.Type, s, n) : Mine(n, n.Identifier.ValueText) is { } p ? SyntaxFactory.ParseExpression(p + n.Identifier.Text).WithTriviaFrom(n) : n;
        string Mine(SimpleNameSyntax n, string name) {
            if (n.Parent is MemberAccessExpressionSyntax m && m.Name == n || n.Parent is MemberBindingExpressionSyntax or NameColonSyntax or NameEqualsSyntax or QualifiedNameSyntax or AliasQualifiedNameSyntax || n.Parent is AssignmentExpressionSyntax { Parent: InitializerExpressionSyntax { RawKind: (int)SyntaxKind.ObjectInitializerExpression } } a && a.Left == n) return null;
            if (s.vars.Any(v => v.name.TrimStart('@') == name) || n.Ancestors().OfType<LambdaExpressionSyntax>().Any(l => l.DescendantNodes().OfType<ParameterSyntax>().Any(p => p.Identifier.ValueText == name))) return null;
            if (s.model.LookupSymbols(s.node.SpanStart, name: name).OfType<IMethodSymbol>().FirstOrDefault(x => x.MethodKind == MethodKind.LocalFunction) is { } f) { Local(f); return null; }
            for (var t = s.type; t != null; t = t.ContainingType)
                for (var b = t; b != null; b = b.BaseType)
                    foreach (var x in b.GetMembers(name)) {
                        if (x is INamedTypeSymbol) continue;
                        if (x.IsStatic) return Name(b, s) + ".";
                        if (s.self && SymbolEqualityComparer.Default.Equals(t, s.type)) return "__this.";
                    }
            return null;
        }
        void Local(IMethodSymbol f) {
            if (!done.Add(f.Name)) return;
            var ps = f.Parameters; string T(ITypeSymbol t) => Name(t, s);
            helpers.Append($"static {(f.ReturnsVoid ? "void" : T(f.ReturnType))} {f.Name}({string.Join(",", ps.Select(p => $"{T(p.Type)} {p.Name}"))}) {{ {(f.ReturnsVoid ? "" : $"return ({T(f.ReturnType)})")}global::IdleCS.Eval.Call(\"{f.Name}\",new object[]{{{string.Join(",", ps.Select(p => p.Name))}}}); }}");
        }
    }
    public static object Get(object o, string name) {
        foreach (var (n, v) in Show.Fields(o)) if (n == name) return v;
        throw new InvalidOperationException($"{name} isn't kept by the program after the constructor");
    }
    public static object Call(string name, object[] a) {
        var l = D.program.assembly.GetTypes().SelectMany(t => t.GetMethods(BindingFlags.Static | BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.DeclaredOnly)).Where(m => m.Name.Contains(">g__" + name + "|")).ToList();
        var f = l.FirstOrDefault(m => m.IsStatic && m.GetParameters().Length == a.Length) ?? throw new InvalidOperationException($"{name} uses variables of the program: it can't be called from here");
        return f.Invoke(null, BindingFlags.DoNotWrapExceptions, null, a, null);
    }
}
