// csi: the interactive mode. Every line is a small program that sees the ones before (a "submission" of C# scripts)
using System; using System.Collections.Generic; using System.Linq; using System.Threading.Tasks;
using Microsoft.CodeAnalysis; using Microsoft.CodeAnalysis.CSharp; using System.Text;
namespace IdleCS;

static class Repl {
    internal static void Run() {
        var parse = new CSharpParseOptions(LanguageVersion.Latest, DocumentationMode.None, SourceCodeKind.Script);
        var options = new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary, usings: ["System", "System.Collections.Generic", "System.IO", "System.Linq", "System.Text", "System.Threading", "System.Threading.Tasks"], concurrentBuild: false, allowUnsafe: true);
        CSharpCompilation before = null; var states = new object[2]; int n = 0; var text = new StringBuilder();
        for (;;) {
            Host.Write(1, text.Length == 0 ? "> " : "* ");
            var l = Console.In.ReadLine();
            if (l == null || text.Length == 0 && l.Trim() is "exit" or "quit" or "#quit" or "exit()") return;
            if (text.Length == 0 && l.Trim() == "") continue;
            text.Append(text.Length == 0 ? "" : "\n").Append(l);
            var tree = CSharpSyntaxTree.ParseText(text.ToString(), parse);
            if (l.Trim() != "" && !SyntaxFactory.IsCompleteSubmission(tree)) continue;
            text.Clear();
            var c = CSharpCompilation.CreateScriptCompilation("csi_" + n + "_" + Environment.TickCount, tree, Compiler.References, options, before, typeof(object));
            var r = Compiler.Emit(c);
            if (!r.good) { foreach (var d in r.diagnostics.Where(d => d.Severity == DiagnosticSeverity.Error)) { var p = d.Location.GetLineSpan().StartLinePosition; Host.Write(2, $"({p.Line + 1},{p.Character + 1}): error {d.Id}: {d.GetMessage(System.Globalization.CultureInfo.InvariantCulture)}\n"); } continue; }
            try {
                var p = new Program(); Compiler.Load(p, r, c.AssemblyName);
                var e = c.GetEntryPoint(default);
                var m = p.assembly.GetType(e.ContainingType.MetadataName).GetMethod(e.MetadataName, System.Reflection.BindingFlags.Static | System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.NonPublic);
                if (states.Length <= n + 1) Array.Resize(ref states, states.Length * 2);
                var v = ((Task<object>)m.Invoke(null, System.Reflection.BindingFlags.DoNotWrapExceptions, null, [states], null)).GetAwaiter().GetResult();
                before = c; n++;
                if (v is System.Collections.IEnumerable q and not string and not System.Collections.ICollection) v = q.Cast<object>().Take(200).ToList();
                if (v != null || Expression(tree)) Host.Write(1, Show.Of(v) + "\n");
            } catch (Exception e) when (!Host.Exiting && !Trace.IsExit(e)) { before = c; n++; Host.Write(2, e.GetType().FullName + ": " + e.Message + "\n"); }
        }
    }
    static bool Expression(SyntaxTree t) => ((Microsoft.CodeAnalysis.CSharp.Syntax.CompilationUnitSyntax)t.GetRoot()).Members.LastOrDefault() is Microsoft.CodeAnalysis.CSharp.Syntax.GlobalStatementSyntax { Statement: Microsoft.CodeAnalysis.CSharp.Syntax.ExpressionStatementSyntax { SemicolonToken.IsMissing: true, Expression: Microsoft.CodeAnalysis.CSharp.Syntax.LiteralExpressionSyntax } };
}
