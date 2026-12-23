package dbg

import (
	"errors"
	"fmt"
	"go/ast"
	"go/constant"
	"go/parser"
	"go/token"
	"reflect"
	"strings"
)

// A value of an expression: a constant without a type yet (c), or a value; several from a call
type val struct {
	c    constant.Value
	v    reflect.Value
	many []reflect.Value
	nilV bool
	typ  reflect.Type // the expression is a type
	pkg  string       // … or the name of a package
}

type fail struct{ s string }

func bad(f string, a ...any) { panic(fail{fmt.Sprintf(f, a...)}) }

type scope struct {
	locals []variable
	pkg    string
}

// The value of an expression, or an assignment: it sees and changes the variables of the program
func eval(src string, locals []variable, pkg string) (out string, failed bool) {
	defer func() {
		if e := recover(); e != nil {
			failed = true
			switch e := e.(type) {
			case fail:
				out = e.s
			case error:
				out = "panic: " + e.Error()
			default:
				out = fmt.Sprint("panic: ", e)
			}
		}
	}()
	s := &scope{locals, pkg}
	x, err := parser.ParseExpr(src)
	if err == nil {
		r := s.expr(x)
		if r.many != nil {
			var t []string
			for _, v := range r.many {
				t = append(t, show(v))
			}
			return strings.Join(t, ", "), false
		}
		if r.typ != nil {
			return typeName(r.typ), false
		}
		if r.pkg != "" {
			bad("%s is a package", r.pkg)
		}
		return show(r.value(nil)), false
	}
	f, e2 := parser.ParseFile(token.NewFileSet(), "", "package p; func _() { "+src+"\n}", 0)
	if e2 != nil {
		m := err.Error()
		if i := strings.Index(m, ": "); i > 0 {
			m = m[i+2:]
		}
		return m, true
	}
	for _, st := range f.Decls[0].(*ast.FuncDecl).Body.List {
		s.stmt(st)
	}
	return "", false
}

func (s *scope) stmt(st ast.Stmt) {
	switch st := st.(type) {
	case *ast.ExprStmt:
		s.expr(st.X)
	case *ast.IncDecStmt:
		op := token.ADD
		if st.Tok == token.DEC {
			op = token.SUB
		}
		s.set(st.X, binary(op, s.expr(st.X), val{c: constant.MakeInt64(1)}))
	case *ast.AssignStmt:
		if st.Tok == token.DEFINE {
			bad("new variables can't be made here: use =")
		}
		var r []val
		if len(st.Rhs) == 1 && len(st.Lhs) > 1 {
			for _, v := range s.expr(st.Rhs[0]).many {
				r = append(r, val{v: v})
			}
		} else {
			for _, x := range st.Rhs {
				r = append(r, s.expr(x))
			}
		}
		if len(r) != len(st.Lhs) {
			bad("assignment mismatch: %d variables but %d values", len(st.Lhs), len(r))
		}
		for i, l := range st.Lhs {
			if st.Tok != token.ASSIGN {
				op := map[token.Token]token.Token{token.ADD_ASSIGN: token.ADD, token.SUB_ASSIGN: token.SUB, token.MUL_ASSIGN: token.MUL,
					token.QUO_ASSIGN: token.QUO, token.REM_ASSIGN: token.REM, token.AND_ASSIGN: token.AND, token.OR_ASSIGN: token.OR,
					token.XOR_ASSIGN: token.XOR, token.SHL_ASSIGN: token.SHL, token.SHR_ASSIGN: token.SHR, token.AND_NOT_ASSIGN: token.AND_NOT}[st.Tok]
				r[i] = binary(op, s.expr(l), r[i])
			}
			s.set(l, r[i])
		}
	default:
		bad("only expressions and assignments can be used here")
	}
}

func (s *scope) set(l ast.Expr, r val) {
	if id, ok := l.(*ast.Ident); ok && id.Name == "_" {
		return
	}
	if ix, ok := l.(*ast.IndexExpr); ok {
		if m := deref(s.expr(ix.X).value(nil)); m.Kind() == reflect.Map {
			open(m).SetMapIndex(s.expr(ix.Index).value(m.Type().Key()), r.value(m.Type().Elem()))
			return
		}
	}
	d := s.expr(l).v
	if !d.IsValid() || !d.CanAddr() {
		bad("it can't be changed")
	}
	open(d).Set(r.value(d.Type()))
}

// fields that aren't exported can be read and changed too
func open(v reflect.Value) reflect.Value {
	if v.CanAddr() && (!v.CanSet() || !v.CanInterface()) {
		return reflect.NewAt(v.Type(), v.Addr().UnsafePointer()).Elem()
	}
	return v
}
func deref(v reflect.Value) reflect.Value {
	for v.IsValid() && (v.Kind() == reflect.Interface || v.Kind() == reflect.Pointer) && !v.IsNil() {
		v = v.Elem()
	}
	return v
}

// The value with type t (nil = the one it has, or the usual one of a constant)
func (x val) value(t reflect.Type) reflect.Value {
	switch {
	case x.typ != nil:
		bad("%s is a type, not a value", typeName(x.typ))
	case x.pkg != "":
		bad("%s is a package", x.pkg)
	case x.many != nil:
		if len(x.many) != 1 {
			bad("the call gives %d values", len(x.many))
		}
		x.v = x.many[0]
	case x.nilV:
		if t == nil {
			return reflect.Value{}
		}
		return reflect.Zero(t)
	}
	if x.c != nil {
		if t == nil || t.Kind() == reflect.Interface {
			switch x.c.Kind() {
			case constant.Bool:
				return reflect.ValueOf(constant.BoolVal(x.c))
			case constant.String:
				return reflect.ValueOf(constant.StringVal(x.c))
			case constant.Int:
				t = reflect.TypeOf(0)
			case constant.Float:
				t = reflect.TypeOf(0.0)
			default:
				t = reflect.TypeOf(complex(0, 0))
			}
		}
		v := reflect.New(t).Elem()
		wrong := func() { bad("cannot use %s as %s", x.c.String(), typeName(t)) }
		switch {
		case t.Kind() == reflect.Bool && x.c.Kind() == constant.Bool:
			v.SetBool(constant.BoolVal(x.c))
		case t.Kind() == reflect.String && x.c.Kind() == constant.String:
			v.SetString(constant.StringVal(x.c))
		case x.c.Kind() == constant.Bool || x.c.Kind() == constant.String:
			wrong()
		case v.CanInt():
			n, ok := constant.Int64Val(constant.ToInt(x.c))
			if constant.ToInt(x.c).Kind() != constant.Int || !ok || v.OverflowInt(n) {
				wrong()
			}
			v.SetInt(n)
		case v.CanUint():
			n, ok := constant.Uint64Val(constant.ToInt(x.c))
			if constant.ToInt(x.c).Kind() != constant.Int || !ok || v.OverflowUint(n) {
				wrong()
			}
			v.SetUint(n)
		case v.CanFloat():
			f, _ := constant.Float64Val(constant.ToFloat(x.c))
			v.SetFloat(f)
		case v.CanComplex():
			c := constant.ToComplex(x.c)
			re, _ := constant.Float64Val(constant.Real(c))
			im, _ := constant.Float64Val(constant.Imag(c))
			v.SetComplex(complex(re, im))
		default:
			wrong()
		}
		return v
	}
	v := x.v
	if !v.IsValid() {
		bad("no value")
	}
	v = open(v)
	if t != nil && v.Type() != t {
		if v.Kind() == reflect.Interface && !v.IsNil() && t.Kind() != reflect.Interface && v.Elem().Type() == t {
			return v.Elem()
		}
		if !v.Type().AssignableTo(t) {
			bad("cannot use a value of type %s as %s", typeName(v.Type()), typeName(t))
		}
	}
	return v
}

var basic = map[string]reflect.Type{
	"bool": reflect.TypeFor[bool](), "string": reflect.TypeFor[string](), "int": reflect.TypeFor[int](), "int8": reflect.TypeFor[int8](),
	"int16": reflect.TypeFor[int16](), "int32": reflect.TypeFor[int32](), "int64": reflect.TypeFor[int64](), "uint": reflect.TypeFor[uint](),
	"uint8": reflect.TypeFor[uint8](), "uint16": reflect.TypeFor[uint16](), "uint32": reflect.TypeFor[uint32](), "uint64": reflect.TypeFor[uint64](),
	"byte": reflect.TypeFor[byte](), "rune": reflect.TypeFor[rune](), "float32": reflect.TypeFor[float32](), "float64": reflect.TypeFor[float64](),
	"complex128": reflect.TypeFor[complex128](), "any": reflect.TypeFor[any](), "error": reflect.TypeFor[error](), "uintptr": reflect.TypeFor[uintptr](),
}

func (s *scope) ident(n string) val {
	for i := len(s.locals) - 1; i >= 0; i-- {
		if s.locals[i].name == n {
			return val{v: s.locals[i].v}
		}
	}
	if p := pkgs[s.pkg]; p != nil {
		if r, ok := p.find(n); ok {
			return r
		}
	}
	switch n {
	case "true", "false":
		return val{c: constant.MakeBool(n == "true")}
	case "nil":
		return val{nilV: true}
	}
	if t := basic[n]; t != nil {
		return val{typ: t}
	}
	for p := range pkgs {
		if p[strings.LastIndexByte(p, '/')+1:] == n {
			return val{pkg: p}
		}
	}
	bad("undefined: %s", n)
	return val{}
}

func (p *pkgInfo) find(n string) (val, bool) {
	for _, v := range p.vars {
		if v.name == n {
			return val{v: v.v}, true
		}
	}
	if f, ok := p.funcs[n]; ok {
		return val{v: f}, true
	}
	if t, ok := p.types[n]; ok {
		return val{typ: t}, true
	}
	return val{}, false
}

func (s *scope) typeOf(x ast.Expr) reflect.Type {
	switch x := x.(type) {
	case *ast.ArrayType:
		e := s.typeOf(x.Elt)
		if x.Len == nil {
			return reflect.SliceOf(e)
		}
		return reflect.ArrayOf(int(s.expr(x.Len).value(reflect.TypeOf(0)).Int()), e)
	case *ast.MapType:
		return reflect.MapOf(s.typeOf(x.Key), s.typeOf(x.Value))
	case *ast.StarExpr:
		return reflect.PointerTo(s.typeOf(x.X))
	case *ast.InterfaceType:
		return basic["any"]
	}
	r := s.expr(x)
	if r.typ == nil {
		bad("it isn't a type")
	}
	return r.typ
}

func (s *scope) expr(x ast.Expr) val {
	switch x := x.(type) {
	case *ast.ParenExpr:
		return s.expr(x.X)
	case *ast.BasicLit:
		return val{c: constant.MakeFromLiteral(x.Value, x.Kind, 0)}
	case *ast.Ident:
		return s.ident(x.Name)
	case *ast.ArrayType, *ast.MapType, *ast.InterfaceType:
		return val{typ: s.typeOf(x)}
	case *ast.SelectorExpr:
		return s.selector(x)
	case *ast.StarExpr:
		r := s.expr(x.X)
		if r.typ != nil {
			return val{typ: reflect.PointerTo(r.typ)}
		}
		v := r.value(nil)
		if v.Kind() != reflect.Pointer {
			bad("it isn't a pointer")
		}
		if v.IsNil() {
			panic(errors.New("invalid memory address or nil pointer dereference"))
		}
		return val{v: v.Elem()}
	case *ast.UnaryExpr:
		if x.Op == token.AND {
			if l, ok := x.X.(*ast.CompositeLit); ok {
				return val{v: s.literal(s.typeOf(l.Type), l).Addr()}
			}
			v := s.expr(x.X).v
			if !v.IsValid() || !v.CanAddr() {
				bad("it has no address")
			}
			return val{v: open(v).Addr()}
		}
		r := s.expr(x.X)
		if r.c != nil {
			return val{c: constant.UnaryOp(x.Op, r.c, 0)}
		}
		v := r.value(nil)
		switch x.Op {
		case token.NOT:
			return val{v: reflect.ValueOf(!v.Bool())}
		case token.SUB:
			return binary(token.SUB, val{c: constant.MakeInt64(0)}, r)
		case token.ADD:
			return r
		case token.XOR:
			return binary(token.XOR, val{c: constant.MakeInt64(-1)}, r)
		}
		bad("%s can't be used here", x.Op)
	case *ast.BinaryExpr:
		if x.Op == token.LAND || x.Op == token.LOR {
			a := s.expr(x.X).value(nil).Bool()
			if a == (x.Op == token.LOR) {
				return val{v: reflect.ValueOf(a)}
			}
			return val{v: reflect.ValueOf(s.expr(x.Y).value(nil).Bool())}
		}
		return binary(x.Op, s.expr(x.X), s.expr(x.Y))
	case *ast.IndexExpr:
		v := s.expr(x.X).value(nil)
		if v.Kind() == reflect.Pointer || v.Kind() == reflect.Interface {
			v = deref(v)
		}
		if v.Kind() == reflect.Map {
			r := v.MapIndex(s.expr(x.Index).value(v.Type().Key()))
			if !r.IsValid() {
				r = reflect.Zero(v.Type().Elem())
			}
			return val{v: r}
		}
		i := integer(s.expr(x.Index))
		if k := v.Kind(); k != reflect.Slice && k != reflect.Array && k != reflect.String {
			bad("a value of type %s has no elements", typeName(v.Type()))
		}
		if i < 0 || i >= v.Len() {
			panic(fmt.Errorf("index out of range [%d] with length %d", i, v.Len()))
		}
		return val{v: v.Index(i)}
	case *ast.SliceExpr:
		v := deref(s.expr(x.X).value(nil))
		if k := v.Kind(); k != reflect.Slice && k != reflect.Array && k != reflect.String {
			bad("a value of type %s can't be sliced", typeName(v.Type()))
		}
		lo, hi := 0, v.Len()
		if x.Low != nil {
			lo = integer(s.expr(x.Low))
		}
		if x.High != nil {
			hi = integer(s.expr(x.High))
		}
		return val{v: v.Slice(lo, hi)}
	case *ast.TypeAssertExpr:
		v := s.expr(x.X).value(nil)
		t := s.typeOf(x.Type)
		if v.Kind() == reflect.Interface {
			v = v.Elem()
		}
		if !v.IsValid() || !v.Type().AssignableTo(t) {
			panic(fmt.Errorf("the value isn't %s", typeName(t)))
		}
		return val{v: v}
	case *ast.CompositeLit:
		return val{v: s.literal(s.typeOf(x.Type), x)}
	case *ast.CallExpr:
		return s.call(x)
	}
	bad("this kind of expression can't be used here")
	return val{}
}

func integer(x val) int {
	v := x.value(nil)
	if v.CanUint() {
		return int(v.Uint())
	}
	if !v.CanInt() {
		bad("it must be an integer")
	}
	return int(v.Int())
}

func (s *scope) literal(t reflect.Type, l *ast.CompositeLit) reflect.Value {
	out := reflect.New(t).Elem()
	item := func(t reflect.Type, x ast.Expr) reflect.Value {
		if c, ok := x.(*ast.CompositeLit); ok && c.Type == nil {
			if t.Kind() == reflect.Pointer {
				return s.literal(t.Elem(), c).Addr()
			}
			return s.literal(t, c)
		}
		return s.expr(x).value(t)
	}
	if t.Kind() == reflect.Map {
		out.Set(reflect.MakeMap(t))
	}
	for i, e := range l.Elts {
		kv, _ := e.(*ast.KeyValueExpr)
		switch t.Kind() {
		case reflect.Struct:
			if kv == nil {
				open(out.Field(i)).Set(item(t.Field(i).Type, e))
				continue
			}
			f := out.FieldByName(kv.Key.(*ast.Ident).Name)
			if !f.IsValid() {
				bad("unknown field %s", kv.Key.(*ast.Ident).Name)
			}
			open(f).Set(item(f.Type(), kv.Value))
		case reflect.Map:
			out.SetMapIndex(item(t.Key(), kv.Key), item(t.Elem(), kv.Value))
		case reflect.Slice:
			out.Set(reflect.Append(out, item(t.Elem(), e)))
		case reflect.Array:
			out.Index(i).Set(item(t.Elem(), e))
		default:
			bad("%s can't be written like this", typeName(t))
		}
	}
	return out
}

func (s *scope) selector(x *ast.SelectorExpr) val {
	r := s.expr(x.X)
	n := x.Sel.Name
	if r.pkg != "" {
		if v, ok := pkgs[r.pkg].find(n); ok {
			return v
		}
		bad("%s.%s isn't available in the debugger", r.pkg, n)
	}
	v := r.value(nil)
	if v.Kind() == reflect.Interface && !v.IsNil() {
		v = v.Elem()
	}
	if m := v.MethodByName(n); m.IsValid() {
		return val{v: m}
	}
	if v.CanAddr() {
		if m := v.Addr().MethodByName(n); m.IsValid() {
			return val{v: m}
		}
	}
	if v.Kind() == reflect.Pointer {
		if v.IsNil() {
			panic(errors.New("invalid memory address or nil pointer dereference"))
		}
		v = v.Elem()
	}
	if v.Kind() == reflect.Struct {
		if f := v.FieldByName(n); f.IsValid() {
			return val{v: f}
		}
		// the methods with a small letter are told by idlego: T.name, func(T or *T, …)
	}
	for _, p := range pkgs {
		for _, k := range []string{typeKey(v.Type()) + "." + n} {
			if f, ok := p.funcs[k]; ok {
				self := v
				if f.Type().In(0).Kind() == reflect.Pointer && v.Kind() != reflect.Pointer {
					if !v.CanAddr() {
						bad("%s needs a variable", n)
					}
					self = open(v).Addr()
				}
				ft := f.Type()
				in := make([]reflect.Type, ft.NumIn()-1)
				for i := range in {
					in[i] = ft.In(i + 1)
				}
				o := make([]reflect.Type, ft.NumOut())
				for i := range o {
					o[i] = ft.Out(i)
				}
				return val{v: reflect.MakeFunc(reflect.FuncOf(in, o, ft.IsVariadic()), func(a []reflect.Value) []reflect.Value {
					a = append([]reflect.Value{self}, a...)
					if ft.IsVariadic() {
						return f.CallSlice(a)
					}
					return f.Call(a)
				})}
			}
		}
	}
	bad("%s has no field or method %s", typeName(v.Type()), n)
	return val{}
}

func typeKey(t reflect.Type) string { return t.PkgPath() + "." + t.Name() }

func (s *scope) call(x *ast.CallExpr) val {
	if id, ok := x.Fun.(*ast.Ident); ok {
		arg := func(i int) val {
			if i >= len(x.Args) {
				bad("not enough arguments for %s", id.Name)
			}
			return s.expr(x.Args[i])
		}
		switch id.Name {
		case "len", "cap":
			a := arg(0)
			if a.c != nil {
				return val{v: reflect.ValueOf(len(constant.StringVal(a.c)))}
			}
			v := deref(a.value(nil))
			if id.Name == "cap" {
				return val{v: reflect.ValueOf(v.Cap())}
			}
			return val{v: reflect.ValueOf(v.Len())}
		case "append":
			v := arg(0).value(nil)
			for i := 1; i < len(x.Args); i++ {
				if x.Ellipsis.IsValid() {
					v = reflect.AppendSlice(v, arg(i).value(v.Type()))
				} else {
					v = reflect.Append(v, arg(i).value(v.Type().Elem()))
				}
			}
			return val{v: v}
		case "delete":
			m := arg(0).value(nil)
			m.SetMapIndex(arg(1).value(m.Type().Key()), reflect.Value{})
			return val{many: []reflect.Value{}}
		case "min", "max":
			r := arg(0)
			for i := 1; i < len(x.Args); i++ {
				o := arg(i)
				if binary(token.LSS, o, r).value(nil).Bool() == (id.Name == "min") {
					r = o
				}
			}
			return r
		case "new":
			return val{v: reflect.New(s.typeOf(x.Args[0]))}
		}
	}
	f := s.expr(x.Fun)
	if f.typ != nil {
		if len(x.Args) != 1 {
			bad("a conversion has one argument")
		}
		return convert(s.expr(x.Args[0]), f.typ)
	}
	v := f.value(nil)
	if v.Kind() != reflect.Func {
		bad("it isn't a function")
	}
	if v.IsNil() {
		panic(errors.New("the function is nil"))
	}
	t := v.Type()
	var in []reflect.Value
	var args []val
	if len(x.Args) == 1 {
		if a := s.expr(x.Args[0]); len(a.many) > 1 {
			for _, m := range a.many {
				args = append(args, val{v: m})
			}
		} else {
			args = append(args, a)
		}
	} else {
		for _, a := range x.Args {
			args = append(args, s.expr(a))
		}
	}
	if n := t.NumIn(); len(args) != n && !(t.IsVariadic() && len(args) >= n-1) {
		bad("the function wants %d arguments, not %d", n, len(args))
	}
	for i, a := range args {
		if t.IsVariadic() && i >= t.NumIn()-1 && !x.Ellipsis.IsValid() {
			in = append(in, a.value(t.In(t.NumIn()-1).Elem()))
		} else {
			in = append(in, a.value(t.In(i)))
		}
	}
	var o []reflect.Value
	if x.Ellipsis.IsValid() {
		o = v.CallSlice(in)
	} else {
		o = v.Call(in)
	}
	if o == nil {
		o = []reflect.Value{}
	}
	return val{many: o}
}

func convert(a val, t reflect.Type) val {
	if a.c != nil && !(t.Kind() == reflect.String && a.c.Kind() == constant.Int) && t.Kind() != reflect.Slice {
		return val{v: a.value(t)}
	}
	v := a.value(nil)
	if !v.IsValid() {
		return val{v: reflect.Zero(t)}
	}
	if !v.CanConvert(t) {
		bad("cannot convert %s to %s", typeName(v.Type()), typeName(t))
	}
	return val{v: v.Convert(t)}
}

func binary(op token.Token, a, b val) val {
	compare := op == token.EQL || op == token.NEQ || op == token.LSS || op == token.LEQ || op == token.GTR || op == token.GEQ
	if a.c != nil && b.c != nil {
		if compare {
			return val{c: constant.MakeBool(constant.Compare(a.c, op, b.c))}
		}
		if op == token.SHL || op == token.SHR {
			n, _ := constant.Uint64Val(b.c)
			return val{c: constant.Shift(constant.ToInt(a.c), op, uint(n))}
		}
		if op == token.QUO && a.c.Kind() == constant.Int && b.c.Kind() == constant.Int {
			op = token.QUO_ASSIGN // the division of integers
		}
		if (op == token.QUO || op == token.QUO_ASSIGN || op == token.REM) && constant.Sign(b.c) == 0 {
			bad("division by zero")
		}
		return val{c: constant.BinaryOp(a.c, op, b.c)}
	}
	if a.nilV || b.nilV {
		o := a
		if a.nilV {
			o = b
		}
		if o.nilV || !compare {
			bad("nil can't be used here")
		}
		return val{v: reflect.ValueOf(o.value(nil).IsNil() == (op == token.EQL))}
	}
	if op == token.SHL || op == token.SHR {
		x, n := a.value(nil), uint(integer(b))
		r := reflect.New(x.Type()).Elem()
		if x.CanInt() {
			if op == token.SHL {
				r.SetInt(x.Int() << n)
			} else {
				r.SetInt(x.Int() >> n)
			}
		} else if op == token.SHL {
			r.SetUint(x.Uint() << n)
		} else {
			r.SetUint(x.Uint() >> n)
		}
		return val{v: r}
	}
	var x, y reflect.Value
	if a.c != nil {
		y = b.value(nil)
		x = a.value(y.Type())
	} else {
		x = a.value(nil)
		y = b.value(x.Type())
	}
	if op == token.EQL || op == token.NEQ {
		return val{v: reflect.ValueOf(x.Equal(y) == (op == token.EQL))}
	}
	yes := func(l, g bool) val {
		switch op {
		case token.LSS:
			return val{v: reflect.ValueOf(l)}
		case token.GTR:
			return val{v: reflect.ValueOf(g)}
		case token.LEQ:
			return val{v: reflect.ValueOf(!g)}
		}
		return val{v: reflect.ValueOf(!l)}
	}
	r := reflect.New(x.Type()).Elem()
	zero := func(z bool) {
		if z && (op == token.QUO || op == token.REM) {
			panic(errors.New("integer divide by zero"))
		}
	}
	wrong := func() { bad("operator %s can't be used with %s", op, typeName(x.Type())) }
	switch {
	case x.CanInt():
		p, q := x.Int(), y.Int()
		if compare {
			return yes(p < q, p > q)
		}
		zero(q == 0)
		r.SetInt(arith(op, p, q, wrong))
	case x.CanUint():
		p, q := x.Uint(), y.Uint()
		if compare {
			return yes(p < q, p > q)
		}
		zero(q == 0)
		r.SetUint(arith(op, p, q, wrong))
	case x.CanFloat():
		p, q := x.Float(), y.Float()
		if compare {
			return yes(p < q, p > q)
		}
		switch op {
		case token.ADD:
			r.SetFloat(p + q)
		case token.SUB:
			r.SetFloat(p - q)
		case token.MUL:
			r.SetFloat(p * q)
		case token.QUO:
			r.SetFloat(p / q)
		default:
			wrong()
		}
	case x.CanComplex() && !compare:
		p, q := x.Complex(), y.Complex()
		switch op {
		case token.ADD:
			r.SetComplex(p + q)
		case token.SUB:
			r.SetComplex(p - q)
		case token.MUL:
			r.SetComplex(p * q)
		case token.QUO:
			r.SetComplex(p / q)
		default:
			wrong()
		}
	case x.Kind() == reflect.String:
		p, q := x.String(), y.String()
		if compare {
			return yes(p < q, p > q)
		}
		if op != token.ADD {
			wrong()
		}
		r.SetString(p + q)
	default:
		wrong()
	}
	return val{v: r}
}

func arith[T int64 | uint64](op token.Token, p, q T, wrong func()) T {
	switch op {
	case token.ADD:
		return p + q
	case token.SUB:
		return p - q
	case token.MUL:
		return p * q
	case token.QUO:
		return p / q
	case token.REM:
		return p % q
	case token.AND:
		return p & q
	case token.OR:
		return p | q
	case token.XOR:
		return p ^ q
	case token.AND_NOT:
		return p &^ q
	}
	wrong()
	return 0
}
