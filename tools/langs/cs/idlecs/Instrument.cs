// The debugger, first part: the calls written in the source. Before every statement
//     if(D.At(ref __f0,12)){var __v=D.Stop(new object[]{this,a,b});if(__v!=null){D.Put(ref a,__v,1);D.Put(ref b,__v,2);}}
// and around every body  D.Frame __f0=null;try{ … }finally{D.Out(__f0);}  so that the call stack is always exact.
// At says (fast) if the app wants to know about statement 12; Stop tells it the line and the values, and gives back the new
// ones if a variable was changed. Everything is added on the same lines, so the lines of the program don't change. A call
// that the compiler doesn't accept (a variable that can't be read there) is taken away, and the rest stays.
using System; using System.Collections.Generic; using System.Linq; using System.Text;
using Microsoft.CodeAnalysis; using Microsoft.CodeAnalysis.CSharp; using Microsoft.CodeAnalysis.CSharp.Syntax; using Microsoft.CodeAnalysis.Text;
namespace IdleCS;

sealed class Stop {
    public int id, line, func; public string file, name; public SyntaxNode node; public SemanticModel model;
    public List<Var> vars = []; public bool self; public INamedTypeSymbol type; public IMethodSymbol method;
}
sealed record Var(string name, ISymbol symbol, ITypeSymbol type, bool writable, bool text);

sealed class Instrument(CSharpCompilation original) {
    const string D_ = "global::IdleCS.D.";
    public bool onlyExit;
    public readonly List<Stop> stops = [];
    readonly HashSet<int> dropped = [];
    sealed record Edit(int at, int order, string text, int stop, int cut = 0);
    readonly Dictionary<SyntaxTree, List<Edit>> edits = [];
    List<Edit> now; SemanticModel model; int functions; int order;

    public int Dropped => dropped.Count;

    public Compiler.Compile? Make() {
        foreach (var t in original.SyntaxTrees) {
            if (t.FilePath == ".usings.cs") continue;
            edits[t] = now = []; model = original.GetSemanticModel(t);
            var root = (CompilationUnitSyntax)t.GetRoot();
            if (!onlyExit) {
                var top = root.Members.OfType<GlobalStatementSyntax>().ToList();
                if (top.Count > 0) {
                    var m = model.GetDeclaredSymbol(root) as IMethodSymbol;
                    var f = new Func(root, functions++, "<Main>", m, Moves(m, root), []);
                    Add(top[0].SpanStart, Frame(f));
                    foreach (var g in top) Statement(g.Statement, f);
                }
                foreach (var m in root.Members.Where(m => m is not GlobalStatementSyntax)) Member(m);
            }
            foreach (var c in root.DescendantNodes().OfType<CatchClauseSyntax>()) {
                const string open = "!global::System.IdleHooks.Exiting";
                if (c.Filter is { } w) { Add(w.FilterExpression.SpanStart, open + "&&("); Add(w.FilterExpression.Span.End, ")", end: true); }
                else Add(c.Block.SpanStart, " when(" + open + ")");
            }
        }
        for (int turn = 0; turn < 8; turn++) {
            var c = original; var where = new Dictionary<SyntaxTree, List<(int from, int to, int stop)>>();
            foreach (var (t, l) in edits) {
                var (text, spans) = Apply(t.GetText().ToString(), l);
                var n = CSharpSyntaxTree.ParseText(SourceText.From(text, Encoding.UTF8), (CSharpParseOptions)t.Options, t.FilePath);
                where[n] = spans; c = c.ReplaceSyntaxTree(t, n);
            }
            if (!onlyExit) c = c.AddReferences(Compiler.own);
            var r = Compiler.Emit(c);
            if (r.good) return r;
            int before = dropped.Count;
            foreach (var d in r.diagnostics.Where(d => d.Severity == DiagnosticSeverity.Error && d.Location.IsInSource)) {
                if (!where.TryGetValue(d.Location.SourceTree, out var l)) continue;
                var s = d.Location.SourceSpan;
                var hit = l.Where(x => x.stop >= 0 && x.from <= s.End && s.Start <= x.to).Select(x => x.stop).ToList();
                if (hit.Count == 0) { var k = l.Where(x => x.stop >= 0 && x.from <= s.Start && !dropped.Contains(x.stop)).ToList(); if (k.Count > 0) hit.Add(k[^1].stop); }
                hit.ForEach(h => dropped.Add(h));
            }
            if (dropped.Count == before) return null;
        }
        return null;
    }
    (string, List<(int, int, int)>) Apply(string s, List<Edit> l) {
        var o = new StringBuilder(); int at = 0; var spans = new List<(int, int, int)>();
        foreach (var e in l.Where(e => e.stop < 0 || !dropped.Contains(e.stop)).OrderBy(e => e.at).ThenBy(e => e.order)) {
            o.Append(s, at, e.at - at); spans.Add((o.Length, o.Length + e.text.Length, e.stop)); o.Append(e.text); at = e.at + e.cut;
        }
        o.Append(s, at, s.Length - at);
        return (o.ToString(), spans);
    }
    // at the same place: what closes comes first (the inner ones before), then what opens (the outer ones before)
    void Add(int at, string text, int stop = -1, bool end = false, int cut = 0) => now.Add(new Edit(at, end ? ++order - 1000000000 : ++order, text, stop, cut));

    sealed record Func(SyntaxNode node, int id, string name, IMethodSymbol symbol, bool moves, List<ISymbol> outer);
    // async methods and iterators go on in pieces: their variables aren't on the stack
    static bool Moves(IMethodSymbol m, SyntaxNode body) => m?.IsAsync == true || body.DescendantNodes(n => n == body || n is not (AnonymousFunctionExpressionSyntax or LocalFunctionStatementSyntax or TypeDeclarationSyntax)).Any(n => n is YieldStatementSyntax or AwaitExpressionSyntax || n is ForEachStatementSyntax { AwaitKeyword.RawKind: not 0 } || n is GlobalStatementSyntax { Statement: LocalDeclarationStatementSyntax { AwaitKeyword.RawKind: not 0 } });

    // --- types and their members
    void Member(SyntaxNode n) {
        switch (n) {
            case BaseNamespaceDeclarationSyntax s: foreach (var m in s.Members) Member(m); break;
            case ExtensionBlockDeclarationSyntax x: foreach (var m in x.Members) Member(m); break;
            case TypeDeclarationSyntax t: foreach (var m in t.Members) Member(m); break;
            case MethodDeclarationSyntax m: Body(m, m.Body, m.ExpressionBody, m.SemicolonToken, m.Identifier.Text); break;
            case ConstructorDeclarationSyntax m: Body(m, m.Body, m.ExpressionBody, m.SemicolonToken, m.Identifier.Text); if (m.Initializer != null) Inner(m.Initializer, null); break;
            case DestructorDeclarationSyntax: break;
            case OperatorDeclarationSyntax m: Body(m, m.Body, m.ExpressionBody, m.SemicolonToken, "operator " + m.OperatorToken.Text); break;
            case ConversionOperatorDeclarationSyntax m: Body(m, m.Body, m.ExpressionBody, m.SemicolonToken, "operator " + m.Type); break;
            case PropertyDeclarationSyntax p: Property(p, p.AccessorList, p.ExpressionBody, p.SemicolonToken, p.Identifier.Text); if (p.Initializer != null) Inner(p.Initializer, null); break;
            case IndexerDeclarationSyntax p: Property(p, p.AccessorList, p.ExpressionBody, p.SemicolonToken, "this[]"); break;
            case EventDeclarationSyntax e when e.AccessorList != null: Property(e, e.AccessorList, null, default, e.Identifier.Text); break;
            case FieldDeclarationSyntax f: Inner(f.Declaration, null); break;
        }
    }
    string Named(SyntaxNode n, string name) { var t = n.Ancestors().OfType<BaseTypeDeclarationSyntax>().FirstOrDefault(); return t == null ? name : t.Identifier.Text + "." + name; }
    void Property(SyntaxNode p, AccessorListSyntax list, ArrowExpressionClauseSyntax arrow, SyntaxToken semi, string name) {
        if (list != null) foreach (var a in list.Accessors) Body(a, a.Body, a.ExpressionBody, a.SemicolonToken, name + "." + a.Keyword.Text);
        if (arrow == null) return;
        var get = (model.GetDeclaredSymbol(p) as IPropertySymbol)?.GetMethod;
        if (get == null) return;
        var f = new Func(arrow, functions++, Named(p, name), get, false, []);
        Arrow(arrow.ArrowToken, arrow.Expression, semi, f, "{get", "}", false);
    }
    void Body(SyntaxNode n, BlockSyntax body, ArrowExpressionClauseSyntax arrow, SyntaxToken semi, string name) {
        if (body == null && arrow == null) return;
        var s = model.GetDeclaredSymbol(n) as IMethodSymbol;
        var f = new Func(n, functions++, Named(n, name), s, Moves(s, (SyntaxNode)body ?? arrow), []);
        if (body != null) Function(body, f); else Arrow(arrow.ArrowToken, arrow.Expression, semi, f, "", "", Silent(s));
    }
    static bool Silent(IMethodSymbol s) => s == null || s.ReturnsVoid || s.IsAsync && s.ReturnType is INamedTypeSymbol { IsGenericType: false };
    static string Frame(Func f) => $"{D_}Frame __f{f.id}=null;";
    static string Out(Func f) => $"}}finally{{{D_}Out(__f{f.id});}}";
    void Function(BlockSyntax b, Func f) {
        Add(b.OpenBraceToken.Span.End, Frame(f) + "try{");
        foreach (var s in b.Statements) Statement(s, f);
        Add(b.CloseBraceToken.SpanStart, Out(f), end: true);
    }
    // => expression  becomes  { Frame __f=null; try { (stop) return expression; } finally { … } }
    void Arrow(SyntaxToken arrow, ExpressionSyntax e, SyntaxToken semi, Func f, string open, string close, bool silent) {
        bool raises = e is ThrowExpressionSyntax; var r = e as RefExpressionSyntax;
        Add(arrow.SpanStart, $"{open}{{{Frame(f)}try{{", cut: arrow.Span.Length);
        Tell(e.SpanStart, e, f, f.node);
        Add(e.SpanStart, silent || raises ? "" : "return ");
        Inner(e, f);
        Add(e.Span.End, ";" + Out(f) + "}" + close, end: true);
        if (semi.RawKind != 0 && semi.Span.Length > 0) Add(semi.SpanStart, "", cut: semi.Span.Length);
    }

    // --- statements
    void Statement(StatementSyntax s, Func f) {
        bool alone = s.Parent is IfStatementSyntax or ElseClauseSyntax or WhileStatementSyntax or DoStatementSyntax or ForStatementSyntax or CommonForEachStatementSyntax or UsingStatementSyntax or LockStatementSyntax or FixedStatementSyntax;
        switch (s) {
            case BlockSyntax b: foreach (var x in b.Statements) Statement(x, f); return;
            case LocalFunctionStatementSyntax l: {
                var m = model.GetDeclaredSymbol(l) as IMethodSymbol;
                var g = new Func(l, functions++, l.Identifier.Text, m, Moves(m, (SyntaxNode)l.Body ?? l.ExpressionBody), Outer(l, m));
                if (l.Body != null) Function(l.Body, g); else if (l.ExpressionBody != null) Arrow(l.ExpressionBody.ArrowToken, l.ExpressionBody.Expression, l.SemicolonToken, g, "", "", Silent(m));
                return;
            }
            case EmptyStatementSyntax: return;
            case LabeledStatementSyntax l: Statement(l.Statement, f); return;
            case CheckedStatementSyntax c: Statement(c.Block, f); return;
            case UnsafeStatementSyntax c: Statement(c.Block, f); return;
        }
        if (alone) Add(s.SpanStart, "{");
        // a loop is told every time its condition is looked at
        var cond = s switch { WhileStatementSyntax w => w.Condition, ForStatementSyntax w => w.Condition, DoStatementSyntax w => w.Condition, _ => null };
        if (cond != null && model.GetConstantValue(cond).HasValue) cond = null;
        if (s is not TryStatementSyntax && (cond == null || s is DoStatementSyntax) && s is not DoStatementSyntax) Tell(s.SpanStart, s, f, s);
        if (cond != null) Tell(cond.SpanStart, cond, f, cond, true);
        switch (s) {
            case IfStatementSyntax i: Inner(i.Condition, f); Statement(i.Statement, f); if (i.Else != null) Statement(i.Else.Statement, f); break;
            case WhileStatementSyntax w: Inner(w.Condition, f); Statement(w.Statement, f); break;
            case DoStatementSyntax w: Statement(w.Statement, f); Inner(w.Condition, f); break;
            case ForStatementSyntax w: if (w.Declaration != null) Inner(w.Declaration, f); foreach (var x in w.Initializers) Inner(x, f); if (w.Condition != null) Inner(w.Condition, f); foreach (var x in w.Incrementors) Inner(x, f); Statement(w.Statement, f); break;
            case CommonForEachStatementSyntax w: Inner(w.Expression, f); Statement(w.Statement, f); break;
            case UsingStatementSyntax w: if (w.Declaration != null) Inner(w.Declaration, f); if (w.Expression != null) Inner(w.Expression, f); Statement(w.Statement, f); break;
            case LockStatementSyntax w: Inner(w.Expression, f); Statement(w.Statement, f); break;
            case FixedStatementSyntax w: Statement(w.Statement, f); break;
            case SwitchStatementSyntax w: Inner(w.Expression, f); foreach (var x in w.Sections) foreach (var y in x.Statements) Statement(y, f); break;
            case TryStatementSyntax t: Statement(t.Block, f); foreach (var c in t.Catches) Statement(c.Block, f); if (t.Finally != null) Statement(t.Finally.Block, f); break;
            default: Inner(s, f); break;
        }
        if (cond != null) Add(cond.Span.End, ")", stops.Count > 0 && ends.TryGetValue(cond, out var id) ? id : -1, end: true);
        if (s is YieldStatementSyntax { Expression: { } given } && Element(f.symbol) is { } type) {
            // the value first, then who asked for it goes on
            Add(s.SpanStart, $"{{{type} __y{order}=", cut: given.SpanStart - s.SpanStart);
            Add(s.Span.End, $"{D_}Leave(__f{f.id});yield return __y{order - 1};}}", end: true);
        }
        if (alone) Add(s.Span.End, "}", end: true);
    }
    readonly Dictionary<SyntaxNode, int> ends = [];

    static string Element(IMethodSymbol m) => m?.ReturnType is INamedTypeSymbol { TypeArguments: [var t] } ? t.ToDisplayString(SymbolDisplayFormat.FullyQualifiedFormat) : m == null ? null : "object";

    // the awaits and the functions inside an expression
    int extra = 1000000;
    void Inner(SyntaxNode n, Func f) {
        if (f?.moves == true) {
            var l = n.DescendantNodesAndSelf(d => d is not AnonymousFunctionExpressionSyntax).OfType<AwaitExpressionSyntax>().ToList();
            var gives = l.Select(a => a.Parent is not ExpressionStatementSyntax && model.GetTypeInfo(a).Type is { SpecialType: not SpecialType.System_Void, IsRefLikeType: false }).ToList();
            int first = extra; extra += l.Count;
            for (int i = 0; i < l.Count; i++) { if (gives[i]) Add(l[i].SpanStart, $"{D_}Back(__f{f.id},", first + i); Add(l[i].Expression.SpanStart, $"{D_}Wait(__f{f.id},", first + i); }
            for (int i = l.Count - 1; i >= 0; i--) Add(l[i].Span.End, gives[i] ? "))" : ")", first + i, end: true);
        }
        foreach (var x in n.DescendantNodesAndSelf(d => d == n || d is not AnonymousFunctionExpressionSyntax).OfType<AnonymousFunctionExpressionSyntax>()) {
            // not the ones that become data (Expression<Func<…>>)
            if (model.GetTypeInfo(x).ConvertedType is INamedTypeSymbol { Name: "Expression" } || model.GetSymbolInfo(x).Symbol is not IMethodSymbol m) continue;
            var g = new Func(x, functions++, "lambda", m, Moves(m, x.Body), Outer(x, m));
            if (x.Block != null) { Function(x.Block, g); continue; }
            var arrow = x is ParenthesizedLambdaExpressionSyntax p ? p.ArrowToken : ((SimpleLambdaExpressionSyntax)x).ArrowToken;
            var e = x.ExpressionBody;
            Tell2(arrow, e, g, Silent(m));
        }
    }
    void Tell2(SyntaxToken arrow, ExpressionSyntax e, Func g, bool silent) {
        Add(arrow.Span.End, $"{{{Frame(g)}try{{");
        Tell(e.SpanStart, e, g, g.node);
        Add(e.SpanStart, silent || e is ThrowExpressionSyntax ? "" : "return ");
        Inner(e, g);
        Add(e.Span.End, ";" + Out(g) + "}", end: true);
    }
    // the variables of the functions around that this one uses
    List<ISymbol> Outer(SyntaxNode n, IMethodSymbol m) {
        var l = new List<ISymbol>();
        if (m == null || Static(n)) return l;
        foreach (var i in n.DescendantNodes().OfType<IdentifierNameSyntax>()) {
            var s = model.GetSymbolInfo(i).Symbol;
            if (s is not (ILocalSymbol or IParameterSymbol) || l.Contains(s, SymbolEqualityComparer.Default)) continue;
            var d = s.DeclaringSyntaxReferences.FirstOrDefault()?.Span;
            if (d is { } p && !n.Span.Contains(p)) l.Add(s);
        }
        return l;
    }
    static bool Static(SyntaxNode n) => n is LocalFunctionStatementSyntax l ? l.Modifiers.Any(SyntaxKind.StaticKeyword) : n is AnonymousFunctionExpressionSyntax a && a.Modifiers.Any(SyntaxKind.StaticKeyword);

    // --- one stop
    void Tell(int at, SyntaxNode n, Func f, SyntaxNode scope, bool condition = false) {
        var p = n.SyntaxTree.GetLineSpan(n.Span).StartLinePosition;
        var s = new Stop { id = stops.Count, line = p.Line + 1, func = f.id, file = n.SyntaxTree.FilePath, name = f.name, node = n, model = model, method = f.symbol, type = f.symbol?.ContainingType ?? model.GetEnclosingSymbol(at)?.ContainingType };
        stops.Add(s);
        var values = new StringBuilder(); var back = new StringBuilder();
        bool inner = f.node is AnonymousFunctionExpressionSyntax or LocalFunctionStatementSyntax;
        s.self = inner ? !Static(f.node) && Instance(f.node) : f.symbol is { IsStatic: false };
        if (s.type?.IsRefLikeType == true || s.self && s.type?.IsValueType == true && inner || s.type?.IsExtension == true) s.self = false;
        if (s.self) values.Append("this,");
        int k = s.self ? 1 : 0;
        foreach (var v in Visible(n, scope, f)) {
            s.vars.Add(v);
            values.Append(v.text ? $"{D_}Text({v.name}.ToString())," : v.name + ",");
            if (v.writable) back.Append($"{D_}Put(ref {v.name},__v,{k});");
            k++;
        }
        var test = $"{D_}{(f.moves ? "Co" : "At")}(ref __f{f.id},{s.id})";
        var array = "new object[]{" + values + "}";
        if (condition) { ends[n] = s.id; Add(at, $"({test}&&{D_}See({array})||true)&&(", s.id); }
        else Add(at, $"if({test}){{var __v={D_}Stop({array});if(__v!=null){{{back}}}}}", s.id);
    }
    static bool Instance(SyntaxNode n) {
        foreach (var a in n.Ancestors()) {
            if (Static(a)) return false;
            if (a is GlobalStatementSyntax) return false;
            if (a is BaseFieldDeclarationSyntax or ConstructorInitializerSyntax or EqualsValueClauseSyntax { Parent: PropertyDeclarationSyntax }) return false;
            if (a is MemberDeclarationSyntax m) return !m.Modifiers.Any(SyntaxKind.StaticKeyword) && a is not OperatorDeclarationSyntax and not ConversionOperatorDeclarationSyntax;
        }
        return false;
    }

    // the variables that have a value at a statement
    IEnumerable<Var> Visible(SyntaxNode n, SyntaxNode at, Func f) {
        var found = new List<(ISymbol s, bool sure)>();
        void Take(SyntaxNode x, bool sure) { if (model.GetDeclaredSymbol(x) is { } s) found.Add((s, sure)); }
        // out var x, (var a, var b) = …, is T x: declared inside an expression
        void Inside(SyntaxNode e) {
            if (e == null) return;
            foreach (var d in e.DescendantNodesAndSelf(y => y is not AnonymousFunctionExpressionSyntax).OfType<SingleVariableDesignationSyntax>()) {
                bool sure = d.Ancestors().OfType<DeclarationExpressionSyntax>().Any();
                for (SyntaxNode y = d; sure && y != e && y != null; y = y.Parent) if (y.Parent is BinaryExpressionSyntax { RawKind: (int)SyntaxKind.LogicalAndExpression or (int)SyntaxKind.LogicalOrExpression or (int)SyntaxKind.CoalesceExpression } b && b.Right == y || y.Parent is ConditionalExpressionSyntax or ConditionalAccessExpressionSyntax or SwitchExpressionArmSyntax) sure = false;
                Take(d, sure);
            }
        }
        void Before(StatementSyntax s) {
            switch (s) {
                case LocalDeclarationStatementSyntax l: foreach (var v in l.Declaration.Variables) { Take(v, v.Initializer != null); Inside(v.Initializer); } break;
                case ExpressionStatementSyntax e: Inside(e.Expression); break;
                case IfStatementSyntax i: Inside(i.Condition); break;
                case LabeledStatementSyntax l: Before(l.Statement); break;
                case ThrowStatementSyntax or ReturnStatementSyntax or YieldStatementSyntax: break;
            }
        }
        for (SyntaxNode x = n; x != null && x != f.node; x = x.Parent) {
            switch (x.Parent) {
                case BlockSyntax b: foreach (var s in b.Statements.TakeWhile(s => s != x)) Before(s); break;
                case SwitchSectionSyntax c: if (x is StatementSyntax) { foreach (var s in c.Statements.TakeWhile(s => s != x)) Before(s); foreach (var l in c.Labels) foreach (var d in l.DescendantNodes().OfType<SingleVariableDesignationSyntax>()) Take(d, false); } break;
                case ForStatementSyntax w: if (w.Declaration != null && x != w.Declaration) foreach (var v in w.Declaration.Variables) Take(v, v.Initializer != null); if (x == w.Statement) Inside(w.Condition); break;
                case ForEachStatementSyntax w: if (x == w.Statement) Take(w, true); break;
                case ForEachVariableStatementSyntax w: if (x == w.Statement) foreach (var d in w.Variable.DescendantNodesAndSelf().OfType<SingleVariableDesignationSyntax>()) Take(d, true); break;
                case UsingStatementSyntax w: if (x == w.Statement) { if (w.Declaration != null) foreach (var v in w.Declaration.Variables) Take(v, true); Inside(w.Expression); } break;
                case FixedStatementSyntax: break;
                case CatchClauseSyntax c: if (c.Declaration is { Identifier.RawKind: not 0 } h) Take(h, true); break;
                case IfStatementSyntax i: if (x != i.Condition) foreach (var d in i.Condition.DescendantNodes(y => y is not AnonymousFunctionExpressionSyntax).OfType<SingleVariableDesignationSyntax>()) Take(d, false); break;
                case WhileStatementSyntax w: if (x == w.Statement) foreach (var d in w.Condition.DescendantNodes().OfType<SingleVariableDesignationSyntax>()) Take(d, false); break;
                case LockStatementSyntax w: Inside(w.Expression); break;
                case SwitchStatementSyntax w: Inside(w.Expression); break;
                case GlobalStatementSyntax g: foreach (var s in ((CompilationUnitSyntax)g.Parent).Members.OfType<GlobalStatementSyntax>().TakeWhile(s => s != g)) Before(s.Statement); break;
            }
        }
        if (f.symbol != null) foreach (var p in f.symbol.Parameters) if (!(p.Name is "args" && f.node is CompilationUnitSyntax)) found.Add((p, p.RefKind != RefKind.Out));
        foreach (var s in f.outer) found.Add((s, true));
        HashSet<ISymbol> assigned = null;
        var names = new HashSet<string>(); bool jumps = false;
        foreach (var (s, sure) in found) {
            var type = (s as ILocalSymbol)?.Type ?? (s as IParameterSymbol)?.Type;
            if (type == null || s.Name == "" || s.Name == "_" || s.IsImplicitlyDeclared && s.Name != "value" || !names.Add(s.Name) || type is IPointerTypeSymbol or IFunctionPointerTypeSymbol || type.TypeKind == TypeKind.Error) continue;
            if (!sure || jumps) {
                if (assigned == null) {
                    assigned = new(SymbolEqualityComparer.Default);
                    try { var d = at is ExpressionSyntax e ? model.AnalyzeDataFlow(e) : at is StatementSyntax st ? model.AnalyzeDataFlow(st) : null; if (d?.Succeeded == true) assigned.UnionWith(d.DefinitelyAssignedOnEntry); } catch (ArgumentException) { }
                }
                if (!assigned.Contains(s)) continue;
            }
            bool outer = f.outer.Contains(s, SymbolEqualityComparer.Default);
            bool span = type.IsRefLikeType;
            if (span && (f.moves || outer || type.Name is not ("Span" or "ReadOnlySpan"))) continue;
            var kind = s is ILocalSymbol a ? a.RefKind : ((IParameterSymbol)s).RefKind;
            if (outer && kind != RefKind.None) continue;
            bool writable = !span && s is ILocalSymbol { IsConst: false, IsForEach: false, IsUsing: false, IsFixed: false } or IParameterSymbol && kind is not (RefKind.In or RefKind.RefReadOnly or RefKind.RefReadOnlyParameter) && !span;
            // the variables of (var a, var b) in foreach can't be changed either
            if (s.DeclaringSyntaxReferences.FirstOrDefault()?.GetSyntax() is SingleVariableDesignationSyntax z && z.Ancestors().OfType<ForEachVariableStatementSyntax>().Any(w => w.Variable.Span.Contains(z.Span))) writable = false;
            yield return new Var((SyntaxFacts.GetKeywordKind(s.Name) != SyntaxKind.None ? "@" : "") + s.Name, s, type, writable, span);
        }
    }
}
