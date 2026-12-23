// Package dbg is the debugger of Idle Pro inside a Go program: idlego writes `if dbg.At(id) { dbg.Tell(id, …) }` before every
// line. The messages are the ones of host.head.js (L, V, go, stop, fast, eval), on the file /.idle/ch.
package dbg

import (
	"reflect"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"syscall"
)

// V is given to the function that lists the variables of a line: name, pointer
type V func(name string, p any)

// N: there are no variables
var N func(V)

type variable struct {
	name string
	v    reflect.Value
}

type pkgInfo struct {
	vars  []variable
	funcs map[string]reflect.Value
	types map[string]reflect.Type
}

var (
	on, slow = true, true
	busy     bool
	last     uint64
	curOff   uintptr
	want     = -1
	wantG    uintptr
	lines    [][]uint64
	files    []string
	fileOf   = map[string]int{}
	pkgs     = map[string]*pkgInfo{}
	ch       = -1
	gids     = map[uintptr]int{} // goroutine → 1, 2, 3…
	gs       []uintptr
	inbuf    []byte
)

func where() (gp, off uintptr)

func init() {
	s, _ := syscall.Getenv("IDLE_FILES")
	files = strings.Split(s, "\n")
	for i, f := range files {
		fileOf[f] = i
	}
	lines = make([][]uint64, len(files))
	fd, err := syscall.Open("/.idle/ch", syscall.O_RDWR, 0)
	if err != nil {
		on = false
	}
	ch = fd
}

// At: must this line be told? id = file<<32 | line<<8 | number on the line
//
//go:noinline
func At(id uint64) bool {
	last = id
	if !on || busy {
		return false
	}
	g, off := where()
	if !slow {
		f, l := id>>32, id>>8&0xffffff
		b := lines[f]
		if !(l>>6 < uint64(len(b)) && b[l>>6]&(1<<(l&63)) != 0) && (want < 0 || g != wantG || int(off) > want) {
			return false
		}
	}
	curOff = off
	return true
}

// Again is At for the line of a `for … range` before the second round and the next ones
//
//go:noinline
func Again(id uint64) bool {
	if last == id {
		last = 0
		return false
	}
	last = id
	if !on || busy {
		return false
	}
	g, off := where()
	if !slow {
		f, l := id>>32, id>>8&0xffffff
		b := lines[f]
		if !(l>>6 < uint64(len(b)) && b[l>>6]&(1<<(l&63)) != 0) && (want < 0 || g != wantG || int(off) > want) {
			return false
		}
	}
	curOff = off
	return true
}

func info(pkg string) *pkgInfo {
	p := pkgs[pkg]
	if p == nil {
		p = &pkgInfo{funcs: map[string]reflect.Value{}, types: map[string]reflect.Type{}}
		pkgs[pkg] = p
	}
	return p
}
func Var(pkg, name string, p any) {
	i := info(pkg)
	i.vars = append(i.vars, variable{name, reflect.ValueOf(p).Elem()})
}
func Func(pkg, name string, f any) { info(pkg).funcs[name] = reflect.ValueOf(f) }
func Type(pkg, name string, p any) { info(pkg).types[name] = reflect.TypeOf(p).Elem() }
func Const(pkg, name string, v any) {
	i := info(pkg)
	i.funcs[name] = reflect.ValueOf(v)
}

func quote(b []byte, s string) []byte {
	b = append(b, '"')
	for _, r := range s {
		switch {
		case r == '"' || r == '\\':
			b = append(b, '\\', byte(r))
		case r < 32 || r == 0x2028 || r == 0x2029:
			b = append(b, `\u`...)
			h := strconv.FormatInt(int64(r), 16)
			b = append(b, "0000"[len(h):]...)
			b = append(b, h...)
		default:
			b = append(b, string(r)...)
		}
	}
	return append(b, '"')
}

func send(b []byte) {
	b = append(b, '\n')
	for len(b) > 0 {
		n, err := syscall.Write(ch, b)
		if err != nil || n <= 0 {
			return
		}
		b = b[n:]
	}
}

func receive() string {
	buf := make([]byte, 4096)
	for {
		for i, c := range inbuf {
			if c == '\n' {
				s := string(inbuf[:i])
				inbuf = append([]byte(nil), inbuf[i+1:]...)
				return s
			}
		}
		n, err := syscall.Read(ch, buf)
		if err != nil || n <= 0 {
			return "go"
		}
		inbuf = append(inbuf, buf[:n]...)
	}
}

// the package of a function: "main.(*T).Add" → main, "a/b.F" → a/b
func split(fn string) (pkg, name string) {
	i := strings.LastIndexByte(fn, '/') + 1
	j := strings.IndexByte(fn[i:], '.')
	if j < 0 {
		return "", fn
	}
	return strings.ReplaceAll(fn[:i+j], "%2e", "."), fn[i+j+1:]
}

func shortName(fn string) string {
	if i := strings.IndexByte(fn, '['); i > 0 && strings.HasSuffix(fn, "]") {
		fn = fn[:i]
	}
	fn = strings.ReplaceAll(fn, "[...]", "")
	pkg, name := split(fn)
	if pkg == mainPkg {
		return name
	}
	return pkg[strings.LastIndexByte(pkg, '/')+1:] + "." + name
}

var mainPkg = "main"

// Main tells which package is shown without its name
func Main(p string) { mainPkg = p }

func values(b []byte, vs []variable) []byte {
	b = append(b, '[')
	for i, v := range vs {
		if i > 0 {
			b = append(b, ',')
		}
		b = append(b, '[')
		b = quote(b, v.name)
		b = append(b, ',')
		b = quote(b, typeName(v.v.Type()))
		b = append(b, ',')
		b = quote(b, show(v.v))
		b = append(b, ']')
	}
	return append(b, ']')
}

func snapshot(id uint64, locals []variable, off uintptr, g uintptr) ([]byte, string) {
	pcs := make([]uintptr, 64)
	for {
		n := runtime.Callers(2, pcs)
		if n < len(pcs) || n > 1<<20 {
			pcs = pcs[:n]
			break
		}
		pcs = make([]uintptr, 2*len(pcs))
	}
	frames := runtime.CallersFrames(pcs)
	line := int(id >> 8 & 0xffffff)
	stack := []byte{'['}
	depth, pkg, fn := 0, "", "?"
	for {
		f, more := frames.Next()
		if i, ok := fileOf[strings.TrimPrefix(f.File, "./")]; ok {
			n := f.Line
			if depth == 0 {
				pkg, _ = split(f.Function)
				fn = shortName(f.Function)
				n = line
			}
			if depth < 100 {
				if depth > 0 {
					stack = append(stack, ',')
				}
				stack = append(stack, '[')
				stack = quote(stack, shortName(f.Function))
				stack = append(stack, ',')
				stack = strconv.AppendInt(stack, int64(n), 10)
				stack = append(stack, ',')
				stack = quote(stack, files[i])
				stack = append(stack, ']')
			}
			depth++
		}
		if !more {
			break
		}
	}
	stack = append(stack, ']')
	if _, ok := gids[g]; !ok {
		gids[g] = len(gids) + 1
		gs = append(gs, g)
	}
	b := append([]byte(nil), `{"file":`...)
	b = quote(b, files[id>>32])
	b = append(b, `,"line":`...)
	b = strconv.AppendInt(b, int64(line), 10)
	b = append(b, `,"func":`...)
	b = quote(b, fn)
	b = append(b, `,"depth":`...)
	b = strconv.AppendInt(b, int64(depth), 10)
	b = append(b, `,"raw":`...)
	b = strconv.AppendInt(b, int64(gids[g])<<27|int64(off), 10)
	b = append(b, `,"thread":`...)
	b = strconv.AppendInt(b, int64(gids[g]), 10)
	b = append(b, `,"locals":`...)
	b = values(b, locals)
	b = append(b, `,"globals":`...)
	var gl []variable
	if p := pkgs[pkg]; p != nil {
		gl = append(gl, p.vars...)
		sort.Slice(gl, func(i, j int) bool { return gl[i].name < gl[j].name })
	}
	b = values(b, gl)
	b = append(b, `,"stack":`...)
	b = append(b, stack...)
	return append(b, '}'), pkg
}

// Tell sends the state of the program and waits for what to do
//
//go:noinline
func Tell(id uint64, list func(V)) bool {
	busy = true
	slow = true
	off := curOff
	g, _ := where()
	var locals []variable
	if list != nil {
		list(func(name string, p any) { locals = append(locals, variable{name, reflect.ValueOf(p).Elem()}) })
	}
	b, pkg := snapshot(id, locals, off, g)
	send(append([]byte{'L'}, b...))
	for {
		r := receive()
		switch {
		case strings.HasPrefix(r, "eval:"):
			text, bad := eval(r[5:], locals, pkg)
			m := append([]byte{'V', '['}, quote(nil, text)...)
			if bad {
				m = append(m, `,true,null]`...)
			} else {
				s, _ := snapshot(id, locals, off, g)
				m = append(append(append(m, `,false,`...), s...), ']')
			}
			send(m)
			continue
		case r == "stop":
			syscall.ProcExit(0)
		case strings.HasPrefix(r, "fast:"):
			part := strings.Split(r, "\t")
			slow = false
			want = -1
			if n, err := strconv.ParseInt(part[1], 10, 64); err == nil && n >= 0 {
				want, wantG = int(n&(1<<27-1)), gs[n>>27-1]
			}
			for i := range lines {
				lines[i] = nil
			}
			for i := 2; i+1 < len(part); i += 2 {
				f, ok := fileOf[part[i]]
				if !ok {
					continue
				}
				for _, t := range strings.Split(part[i+1], ",") {
					l, _ := strconv.Atoi(t)
					for l>>6 >= len(lines[f]) {
						lines[f] = append(lines[f], 0)
					}
					lines[f][l>>6] |= 1 << (l & 63)
				}
			}
		}
		busy = false
		return true
	}
}
