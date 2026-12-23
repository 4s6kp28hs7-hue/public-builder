package main

import (
	"fmt"
	"go/ast"
	"go/constant"
	"go/importer"
	"go/token"
	"go/types"
	"io"
	"os"
	"sort"
	"strings"
)

type insert struct {
	at   int
	text string
}

// the packages whose functions can be used in WATCH and in the Debug Console, if the program imports them
var handy = map[string]bool{"strings": true, "strconv": true, "math": true, "fmt": true, "sort": true, "unicode": true, "errors": true, "time": true, "bytes": true, "os": true, "unicode/utf8": true, "path": true, "math/bits": true, "encoding/json": true, "math/rand": true, "regexp": true}

type loader struct {
	std  types.Importer
	mine map[string]*types.Package
	mp   map[string]string
}

func (l *loader) Import(p string) (*types.Package, error) {
	if r := l.mp[p]; r != "" {
		p = r
	}
	if q := l.mine[p]; q != nil {
		return q, nil
	}
	return l.std.Import(p)
}

// Every file is written in /w with the calls of the debugger; the types say which variables a line can see
func instrument() {
	defer func() {
		if e := recover(); e != nil {
			plan.Failed = fmt.Sprint("idlego: ", e)
		}
	}()
	ld := &loader{mine: map[string]*types.Package{}, std: importer.ForCompiler(fset, "gc", func(p string) (io.ReadCloser, error) { return os.Open("/std/" + p + ".a") })}
	texts := map[string]string{}
	seenStd := map[string]bool{}
	for _, p := range plan.Pkgs {
		if p.Files[0] == "_testmain.go" {
			continue
		}
		var files []*ast.File
		for _, n := range p.Files {
			s := read(n)
			if s.f == nil {
				plan.Failed = "syntax"
				return
			}
			files = append(files, s.f)
		}
		ld.mp = p.Map
		info := &types.Info{Types: map[ast.Expr]types.TypeAndValue{}, Defs: map[*ast.Ident]types.Object{}}
		conf := types.Config{Importer: ld, Sizes: types.SizesFor("gc", "wasm"), GoVersion: p.Lang, Error: func(err error) { plan.Failed = "types: " + err.Error() }}
		tp, _ := conf.Check(p.Path, fset, files, info)
		if plan.Failed != "" {
			return
		}
		ld.mine[p.Path] = tp
		for i, f := range files {
			w := &writer{info: info, pkg: tp, file: len(plan.Files), tok: fset.File(f.Pos()), scope: tp.Scope()}
			w.whole(f)
			plan.Files = append(plan.Files, p.Files[i])
			texts[p.Files[i]] = w.apply(in.Files[p.Files[i]], f)
			for _, im := range f.Imports {
				seenStd[strings.Trim(im.Path.Value, "\"`")] = true
			}
		}
		// what the debugger can call and show
		var b strings.Builder
		fmt.Fprintf(&b, "package %s; import idle_ \"idle/dbg\"; import _ \"idle/std\"\nfunc init() {\n", files[0].Name.Name)
		if p.Path == plan.Main {
			fmt.Fprintf(&b, "idle_.Main(%q)\n", p.Path)
		}
		for _, n := range tp.Scope().Names() {
			o := tp.Scope().Lookup(n)
			if n == "_" || n == "main" || n == "init" {
				continue
			}
			switch o := o.(type) {
			case *types.Var:
				fmt.Fprintf(&b, "idle_.Var(%q,%q,&%s)\n", p.Path, n, n)
			case *types.Func:
				if o.Signature().TypeParams().Len() == 0 {
					fmt.Fprintf(&b, "idle_.Func(%q,%q,%s)\n", p.Path, n, n)
				}
			case *types.Const:
				telling(&b, p.Path, n, n, o)
			case *types.TypeName:
				nt, ok := o.Type().(*types.Named)
				if !ok || o.IsAlias() || nt.TypeParams().Len() > 0 {
					continue
				}
				if it, ok := nt.Underlying().(*types.Interface); ok && !it.IsMethodSet() {
					continue
				}
				fmt.Fprintf(&b, "idle_.Type(%q,%q,(*%s)(nil))\n", p.Path, n, n)
				for i := 0; i < nt.NumMethods(); i++ {
					m := nt.Method(i)
					if m.Exported() || m.Name() == "_" || types.IsInterface(nt) {
						continue
					}
					star := ""
					if _, ok := m.Signature().Recv().Type().(*types.Pointer); ok {
						star = "*"
					}
					fmt.Fprintf(&b, "idle_.Func(%q,%q,(%s%s).%s)\n", p.Path, p.Path+"."+n+"."+m.Name(), star, n, m.Name())
				}
			}
		}
		b.WriteString("}\n")
		p.Reg = "idle_" + fmt.Sprint(len(ld.mine)) + ".go"
		texts[p.Reg] = b.String()
	}
	// the functions of the standard library, told by the first package
	var b strings.Builder
	var l []string
	for p := range seenStd {
		if handy[p] {
			l = append(l, p)
		}
	}
	sort.Strings(l)
	body := ""
	for i, p := range l {
		tp, err := ld.std.Import(p)
		if err != nil {
			continue
		}
		as := fmt.Sprintf("p%d", i)
		var c strings.Builder
		for _, n := range tp.Scope().Names() {
			o := tp.Scope().Lookup(n)
			if !o.Exported() || p == "os" && n != "Args" && n != "Getenv" {
				continue
			}
			switch o := o.(type) {
			case *types.Func:
				if o.Signature().TypeParams().Len() == 0 {
					fmt.Fprintf(&c, "idle_.Func(%q,%q,%s.%s)\n", p, n, as, n)
				}
			case *types.Const:
				telling(&c, p, n, as+"."+n, o)
			case *types.Var:
				if p == "os" {
					fmt.Fprintf(&c, "idle_.Var(%q,%q,&%s.%s)\n", p, n, as, n)
				}
			}
		}
		if c.Len() > 0 {
			fmt.Fprintf(&b, "import %s %q\n", as, p)
			body += c.String()
		}
	}
	as := "idle_"
	if body == "" {
		as = "_"
	}
	texts["idle_std.go"] = "package idlestd; import " + as + " \"idle/dbg\"\n" + b.String() + "func init() {\n" + body + "}\n"
	plan.Pkgs = append([]*Pkg{{Path: "idle/std", Files: []string{"idle_std.go"}, Imports: append(l, "idle/dbg"), Lang: "go1.26"}}, plan.Pkgs...)
	for n, t := range texts {
		if err := os.WriteFile("/w/"+n, []byte(t), 0644); err != nil {
			plan.Failed = err.Error()
			return
		}
	}
}

// a constant, if it fits in the type it gets
func telling(b io.Writer, pkg, n, x string, o *types.Const) {
	t, ok := types.Default(o.Type()).Underlying().(*types.Basic)
	if !ok {
		return
	}
	if t.Info()&types.IsInteger != 0 {
		if _, exact := constant.Int64Val(o.Val()); !exact {
			return
		}
	}
	fmt.Fprintf(b, "idle_.Const(%q,%q,%s)\n", pkg, n, x)
}

type writer struct {
	info  *types.Info
	pkg   *types.Package
	scope *types.Scope
	file  int
	tok   *token.File
	ins   []insert
	n     int
}

func (w *writer) off(p token.Pos) int { return w.tok.Offset(p) }
func (w *writer) put(p token.Pos, s string) {
	w.ins = append(w.ins, insert{w.off(p), s})
}

func (w *writer) apply(src string, f *ast.File) string {
	if len(w.ins) == 0 {
		return src
	}
	w.ins = append(w.ins, insert{w.off(f.Name.End()), "; import idle_ \"idle/dbg\""})
	sort.SliceStable(w.ins, func(i, j int) bool { return w.ins[i].at < w.ins[j].at })
	var b strings.Builder
	at := 0
	for _, i := range w.ins {
		b.WriteString(src[at:i.at])
		b.WriteString(i.text)
		at = i.at
	}
	b.WriteString(src[at:])
	return b.String()
}

func (w *writer) id(line int) uint64 {
	w.n++
	return uint64(w.file)<<32 | uint64(line)<<8 | uint64(w.n&255)
}

// the variables a line at p can see, the ones of the functions around it included
func (w *writer) vars(p token.Pos) string {
	in := w.scope.Innermost(p)
	if in == nil {
		return "idle_.N"
	}
	var l []*types.Var
	done := map[string]bool{}
	for s := in; s != nil && s.Parent() != w.scope && s != w.scope; s = s.Parent() {
		for _, n := range s.Names() {
			if done[n] || n == "_" || strings.HasPrefix(n, "idle_") {
				continue
			}
			_, o := in.LookupParent(n, p)
			v, ok := o.(*types.Var)
			if o == nil {
				continue
			}
			if ok && v.Parent() == w.scope {
				continue
			}
			done[n] = true
			if ok {
				l = append(l, v)
			}
		}
	}
	if len(l) == 0 {
		return "idle_.N"
	}
	sort.Slice(l, func(i, j int) bool { return l[i].Pos() < l[j].Pos() })
	var b strings.Builder
	b.WriteString("func(idleV_ idle_.V){")
	for _, v := range l {
		fmt.Fprintf(&b, "idleV_(%q,&%s);", v.Name(), v.Name())
	}
	b.WriteString("}")
	return b.String()
}

func (w *writer) list(l []ast.Stmt) {
	last := 0
	for _, s := range l {
		in := s
		for {
			if x, ok := in.(*ast.LabeledStmt); ok {
				in = x.Stmt
				continue
			}
			break
		}
		switch x := in.(type) {
		case *ast.EmptyStmt, *ast.BlockStmt, *ast.CaseClause, *ast.CommClause:
			continue
		case *ast.DeclStmt:
			if g := x.Decl.(*ast.GenDecl); g.Tok != token.VAR {
				continue
			}
		case *ast.ForStmt:
			if w.cond(x.Cond) {
				continue
			}
		}
		line := w.tok.Line(in.Pos())
		if line == last {
			continue
		}
		last = line
		id := w.id(line)
		w.put(s.Pos(), fmt.Sprintf("if idle_.At(%d){idle_.Tell(%d,%s)};", id, id, w.vars(s.Pos())))
		if r, ok := in.(*ast.RangeStmt); ok {
			p := r.Body.Lbrace + 1
			w.put(p, fmt.Sprintf("if idle_.Again(%d){idle_.Tell(%d,%s)};", id, id, w.vars(p)))
		}
	}
}

// can the condition of a for (or of an else if) be told? It's evaluated at every round
func (w *writer) cond(x ast.Expr) bool {
	if x == nil {
		return false
	}
	_, ok := w.info.TypeOf(x).(*types.Basic)
	return ok
}
func (w *writer) wrap(x ast.Expr) {
	if !w.cond(x) {
		return
	}
	id := w.id(w.tok.Line(x.Pos()))
	w.put(x.Pos(), fmt.Sprintf("(!idle_.At(%d)||idle_.Tell(%d,%s))&&(", id, id, w.vars(x.Pos())))
	w.put(x.End(), ")")
}

func (w *writer) whole(f *ast.File) {
	ast.Inspect(f, func(n ast.Node) bool {
		switch n := n.(type) {
		case *ast.BlockStmt:
			w.list(n.List)
		case *ast.CaseClause:
			w.list(n.Body)
		case *ast.CommClause:
			w.list(n.Body)
		case *ast.ForStmt:
			w.wrap(n.Cond)
		case *ast.IfStmt:
			if e, ok := n.Else.(*ast.IfStmt); ok {
				w.wrap(e.Cond)
			}
		}
		return true
	})
}
