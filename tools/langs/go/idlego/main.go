// idlego does in Idle Pro what the go command does around the compiler (it runs in the page, tools/langs/go.part.js):
//
//	idlego plan    /in.json → /plan.json: the files and the packages of a program, in the order to compile them
//	idlego debug   the same files, written again in /w with the calls of the debugger (idle/dbg) before every line
//	idlego fmt     gofmt
package main

import (
	"encoding/json"
	"fmt"
	"go/ast"
	"go/build/constraint"
	"go/format"
	"go/parser"
	"go/token"
	"os"
	"path"
	"regexp"
	"sort"
	"strings"
)

type Input struct {
	Files map[string]string // the .go files and the go.mod files of the folder
	File  string            // the one to run
	Test  bool
	Whole bool // go run . : the whole package
	Std   map[string]bool
}

type Pkg struct {
	Path    string // what -p says
	Files   []string
	Imports []string          // as written
	Map     map[string]string // written → real (the package being tested)
	Lang    string
	Reg     string // the file that tells the debugger the functions and the variables
}

type Problem struct {
	File string
	Line int
	Col  int
	Msg  string
}

type Plan struct {
	Main     string // the package of the file (what a traceback says)
	Pkgs     []*Pkg
	Std      []string
	Problems []Problem
	Gen      map[string]string // files that are made: the main package of a test
	Failed   string            // debug: the source couldn't be prepared
	Files    []string          // debug: the numbers of the files
}

var in Input
var fset = token.NewFileSet()
var plan = &Plan{Gen: map[string]string{}}

func problem(f string, line, col int, msg string, a ...any) {
	plan.Problems = append(plan.Problems, Problem{f, line, col, fmt.Sprintf(msg, a...)})
}

func main() {
	b, err := os.ReadFile("/in.json")
	if err != nil {
		fmt.Println(err)
		os.Exit(2)
	}
	if os.Args[1] == "fmt" {
		var files map[string]string
		json.Unmarshal(b, &files)
		out := map[string][]string{}
		for n, src := range files {
			r, err := format.Source([]byte(src))
			if err != nil {
				out[n] = []string{"", err.Error()}
			} else {
				out[n] = []string{string(r), ""}
			}
		}
		write("/plan.json", out)
		return
	}
	if err := json.Unmarshal(b, &in); err != nil {
		fmt.Println(err)
		os.Exit(2)
	}
	if os.Args[1] == "debug" {
		p, _ := os.ReadFile("/plan.json")
		json.Unmarshal(p, plan)
		instrument()
	} else {
		makePlan()
	}
	write("/plan.json", plan)
}

func write(p string, v any) {
	b, _ := json.Marshal(v)
	if err := os.WriteFile(p, b, 0644); err != nil {
		fmt.Println(err)
		os.Exit(2)
	}
}

type source struct {
	name string
	f    *ast.File
	main bool
}

var parsed = map[string]*source{}

func read(n string) *source {
	if s := parsed[n]; s != nil {
		return s
	}
	f, _ := parser.ParseFile(fset, n, in.Files[n], parser.ParseComments|parser.SkipObjectResolution)
	s := &source{name: n, f: f}
	if f != nil {
		for _, d := range f.Decls {
			if d, ok := d.(*ast.FuncDecl); ok && d.Recv == nil && d.Name.Name == "main" && f.Name.Name == "main" {
				s.main = true
			}
		}
	}
	parsed[n] = s
	return s
}

const goos, goarch = "wasip1", "wasm"

var osNames = map[string]bool{"aix": true, "android": true, "darwin": true, "dragonfly": true, "freebsd": true, "illumos": true, "ios": true, "js": true,
	"linux": true, "netbsd": true, "openbsd": true, "plan9": true, "solaris": true, "wasip1": true, "windows": true}
var archNames = map[string]bool{"386": true, "amd64": true, "arm": true, "arm64": true, "loong64": true, "mips": true, "mips64": true,
	"mips64le": true, "mipsle": true, "ppc64": true, "ppc64le": true, "riscv64": true, "s390x": true, "wasm": true}
var release = regexp.MustCompile(`^go1\.(\d+)$`)

func tag(t string) bool {
	if m := release.FindStringSubmatch(t); m != nil {
		n := 0
		fmt.Sscan(m[1], &n)
		return n <= 26
	}
	return t == goos || t == goarch || t == "gc"
}

// is the file for this system? (its name and its //go:build line)
func fits(n string) bool {
	base := strings.TrimSuffix(strings.TrimSuffix(path.Base(n), ".go"), "_test")
	if strings.HasPrefix(base, "_") || strings.HasPrefix(base, ".") {
		return false
	}
	p := strings.Split(base, "_")
	if k := len(p); k > 1 {
		if archNames[p[k-1]] {
			if p[k-1] != goarch || k > 2 && osNames[p[k-2]] && p[k-2] != goos {
				return false
			}
		} else if osNames[p[k-1]] && p[k-1] != goos {
			return false
		}
	}
	for _, l := range strings.Split(in.Files[n], "\n") {
		l = strings.TrimSpace(l)
		if constraint.IsGoBuild(l) {
			x, err := constraint.Parse(l)
			return err != nil || x.Eval(tag)
		}
		if l != "" && !strings.HasPrefix(l, "//") && !strings.HasPrefix(l, "/*") && !strings.HasPrefix(l, "*") {
			break
		}
	}
	return true
}

func dirOf(n string) string {
	if d := path.Dir(n); d != "." {
		return d
	}
	return ""
}
func join(a, b string) string {
	if a == "" {
		return b
	}
	return path.Join(a, b)
}

// the .go files of a folder
func inDir(dir string) []string {
	var l []string
	for n := range in.Files {
		if strings.HasSuffix(n, ".go") && dirOf(n) == dir && fits(n) {
			l = append(l, n)
		}
	}
	sort.Strings(l)
	return l
}

// The module of a folder: where its go.mod is, its name, the version of the language
type module struct {
	dir, name, lang string
	found           bool
	replace         map[string]string
}

func moduleOf(dir string) module {
	for d := dir; ; d = dirOf(d) {
		if t, ok := in.Files[join(d, "go.mod")]; ok {
			m := module{dir: d, found: true, lang: "go1.16", replace: map[string]string{}}
			for _, l := range strings.Split(t, "\n") {
				l, _, _ = strings.Cut(l, "//")
				f := strings.Fields(l)
				if len(f) > 1 && f[0] == "module" {
					m.name = strings.Trim(f[1], `"`)
				}
				if len(f) > 1 && f[0] == "go" {
					v := strings.Split(f[1], ".")
					if len(v) > 1 {
						m.lang = "go" + v[0] + "." + strings.TrimRight(v[1], "abcdefghijklmnopqrstuvwxyz0123456789"[:26])
						minor := 0
						fmt.Sscan(v[1], &minor)
						if minor > 26 {
							m.lang = "go1.26"
						}
					}
				}
				for i, w := range f {
					if w == "=>" && i > 0 && i+1 < len(f) && strings.HasPrefix(f[i+1], ".") {
						k := 0
						if f[0] == "replace" {
							k = 1
						}
						m.replace[f[k]] = path.Join("/", d, f[i+1])[1:]
					}
				}
			}
			return m
		}
		if d == "" {
			return module{dir: dir, name: "", lang: "go1.26"}
		}
	}
}

// where the files of an imported package are (false: it isn't in the folder)
func find(m module, imp string) (string, bool) {
	try := func(d string) bool {
		for _, n := range inDir(d) {
			if !strings.HasSuffix(n, "_test.go") {
				return true
			}
		}
		return false
	}
	if m.found && m.name != "" && (imp == m.name || strings.HasPrefix(imp, m.name+"/")) {
		d := join(m.dir, strings.TrimPrefix(strings.TrimPrefix(imp, m.name), "/"))
		return d, try(d)
	}
	for k, d := range m.replace {
		if imp == k || strings.HasPrefix(imp, k+"/") {
			d := join(d, strings.TrimPrefix(strings.TrimPrefix(imp, k), "/"))
			return d, try(d)
		}
	}
	if d := join(m.dir, "vendor/"+imp); try(d) {
		return d, true
	}
	return "", false
}

func imports(files []string) ([]string, map[string]token.Position) {
	at := map[string]token.Position{}
	for _, n := range files {
		f := read(n).f
		if f == nil {
			continue
		}
		for _, i := range f.Imports {
			p := strings.Trim(i.Path.Value, "\"`")
			if _, ok := at[p]; !ok {
				at[p] = fset.Position(i.Path.Pos())
			}
		}
	}
	var l []string
	for p := range at {
		l = append(l, p)
	}
	sort.Strings(l)
	return l, at
}

var state = map[string]int{} // 1 = being done, 2 = done
var std = map[string]bool{}

// Adds a package and, before it, what it imports
func add(m module, p string, files []string, renamed map[string]string) {
	state[p] = 1
	imp, at := imports(files)
	pkg := &Pkg{Path: p, Files: files, Lang: m.lang, Map: renamed}
	for _, i := range imp {
		pos := at[i]
		if i == "C" {
			problem(pos.Filename, pos.Line, pos.Column, "import \"C\": cgo isn't available in Idle Pro")
			continue
		}
		pkg.Imports = append(pkg.Imports, i)
		if renamed[i] != "" || i == "unsafe" {
			continue
		}
		if in.Std[i] {
			std[i] = true
			continue
		}
		if state[i] == 2 {
			continue
		}
		d, ok := find(m, i)
		if !ok {
			first, _, _ := strings.Cut(i, "/")
			switch {
			case m.found && m.name != "" && (i == m.name || strings.HasPrefix(i, m.name+"/")):
				problem(pos.Filename, pos.Line, pos.Column, "package %s: no Go files in %s", i, "./"+d)
			case strings.Contains(first, "."):
				problem(pos.Filename, pos.Line, pos.Column, "no package %s: Go in Idle Pro has the standard library and the packages of your folder, it can't download modules (their source can be put in a folder \"vendor\")", i)
			case !m.found:
				problem(pos.Filename, pos.Line, pos.Column, "package %s is not in std (to import a folder of yours, add a go.mod file with \"module name\" and import \"name/folder\")", i)
			default:
				problem(pos.Filename, pos.Line, pos.Column, "package %s is not in std", i)
			}
			continue
		}
		if state[i] == 1 {
			problem(pos.Filename, pos.Line, pos.Column, "import cycle not allowed: %s", i)
			continue
		}
		var l []string
		name := ""
		for _, n := range inDir(d) {
			if strings.HasSuffix(n, "_test.go") {
				continue
			}
			if s := read(n); s.f != nil {
				if name != "" && name != s.f.Name.Name {
					problem(n, 1, 1, "found packages %s and %s in %s", name, s.f.Name.Name, "./"+d)
				}
				name = s.f.Name.Name
			}
			l = append(l, n)
		}
		if name == "main" {
			problem(pos.Filename, pos.Line, pos.Column, "import \"%s\" is a program, not an importable package", i)
			continue
		}
		add(moduleOf(d), i, l, nil)
	}
	state[p] = 2
	plan.Pkgs = append(plan.Pkgs, pkg)
}

// The package of the file: all of it if it's a real one (one main), otherwise the file and the others with what it uses
func packageOf(file string) []string {
	me := read(file)
	if me.f == nil {
		return []string{file}
	}
	others := []*source{}
	mains := 0
	for _, n := range inDir(dirOf(file)) {
		if n == file || strings.HasSuffix(n, "_test.go") {
			continue
		}
		if s := read(n); s.f != nil && s.f.Name.Name == me.f.Name.Name {
			if s.main {
				mains++
			}
			others = append(others, s)
		}
	}
	files := []string{file}
	if mains == 0 || in.Whole && !me.main {
		for _, s := range others {
			files = append(files, s.name)
		}
		sort.Strings(files)
		return files
	}
	// more programs in the same folder: exercises. A file is added when it declares something that is missing, or the methods
	// of a type
	have, want := map[string]bool{}, map[string]bool{}
	types := map[string]bool{}
	take := func(s *source) {
		for _, d := range s.f.Decls {
			switch d := d.(type) {
			case *ast.FuncDecl:
				if d.Recv == nil {
					have[d.Name.Name] = true
				}
			case *ast.GenDecl:
				for _, sp := range d.Specs {
					switch sp := sp.(type) {
					case *ast.TypeSpec:
						have[sp.Name.Name] = true
						types[sp.Name.Name] = true
					case *ast.ValueSpec:
						for _, n := range sp.Names {
							have[n.Name] = true
						}
					}
				}
			}
		}
		ast.Inspect(s.f, func(n ast.Node) bool {
			if id, ok := n.(*ast.Ident); ok {
				want[id.Name] = true
			}
			return true
		})
	}
	take(me)
	for again := true; again; {
		again = false
		for i, s := range others {
			if s == nil || s.main {
				continue
			}
			use := false
			for _, d := range s.f.Decls {
				switch d := d.(type) {
				case *ast.FuncDecl:
					if d.Recv == nil {
						use = use || want[d.Name.Name] && !have[d.Name.Name]
					} else if len(d.Recv.List) > 0 {
						t := d.Recv.List[0].Type
						for {
							if x, ok := t.(*ast.StarExpr); ok {
								t = x.X
							} else if x, ok := t.(*ast.IndexExpr); ok {
								t = x.X
							} else {
								break
							}
						}
						if id, ok := t.(*ast.Ident); ok && types[id.Name] {
							use = true
						}
					}
				case *ast.GenDecl:
					for _, sp := range d.Specs {
						switch sp := sp.(type) {
						case *ast.TypeSpec:
							use = use || want[sp.Name.Name] && !have[sp.Name.Name]
						case *ast.ValueSpec:
							for _, n := range sp.Names {
								use = use || want[n.Name] && !have[n.Name]
							}
						}
					}
				}
			}
			if use {
				take(s)
				files = append(files, s.name)
				others[i] = nil
				again = true
			}
		}
	}
	sort.Strings(files)
	return files
}

func makePlan() {
	me := read(in.File)
	dir := dirOf(in.File)
	m := moduleOf(dir)
	if in.Test {
		makeTest(m, dir)
	} else {
		if me.f != nil && me.f.Name.Name != "main" && me.f.Name.Name != "_" {
			problem(in.File, fset.Position(me.f.Name.Pos()).Line, 1, "package %s is not a main package: run a file with package main (or a test, x_test.go)", me.f.Name.Name)
			return
		}
		files := packageOf(in.File)
		has := false
		for _, n := range files {
			has = has || read(n).main
		}
		if !has && me.f != nil && len(me.f.Decls) > 0 {
			problem(in.File, 1, 1, "function main is undeclared in the main package")
			return
		}
		plan.Main = "main"
		add(m, "main", files, nil)
	}
	for p := range std {
		plan.Std = append(plan.Std, p)
	}
	sort.Strings(plan.Std)
}

// go test: the package with its _test.go files, the package x_test, and a program that runs the tests
func makeTest(m module, dir string) {
	var files, inside, outside []string
	name := ""
	for _, n := range inDir(dir) {
		s := read(n)
		if s.f == nil {
			continue
		}
		switch {
		case !strings.HasSuffix(n, "_test.go"):
			files = append(files, n)
			name = s.f.Name.Name
		case strings.HasSuffix(s.f.Name.Name, "_test"):
			outside = append(outside, n)
		default:
			inside = append(inside, n)
			if name == "" {
				name = s.f.Name.Name
			}
		}
	}
	// a folder of exercises: only the files the test uses
	mains := 0
	for _, n := range files {
		if read(n).main {
			mains++
		}
	}
	if mains > 1 && strings.HasSuffix(in.File, "_test.go") && len(outside) == 0 {
		l := packageOf(in.File)
		files, inside = nil, nil
		for _, n := range l {
			if strings.HasSuffix(n, "_test.go") {
				inside = append(inside, n)
			} else {
				files = append(files, n)
			}
		}
	}
	p := path.Base(dir)
	if p == "." || p == "" || p == "/" {
		p = "test"
	}
	if m.found && m.name != "" {
		p = strings.TrimSuffix(m.name+"/"+strings.TrimPrefix(strings.TrimPrefix(dir, m.dir), "/"), "/")
	}
	if in.Std[p] || p == "main" {
		p = "test/" + p
	}
	plan.Main = p
	if len(inside)+len(outside) == 0 {
		problem(in.File, 0, 0, "no test files (their names end in _test.go)")
		return
	}
	var tests, benches, fuzz, examples []string
	mainFn := ""
	scan := func(l []string, as string) {
		for _, n := range l {
			for _, d := range read(n).f.Decls {
				d, ok := d.(*ast.FuncDecl)
				if !ok || d.Recv != nil {
					continue
				}
				is := func(pre string) bool {
					r := strings.TrimPrefix(d.Name.Name, pre)
					return r != d.Name.Name && (r == "" || !(r[0] >= 'a' && r[0] <= 'z'))
				}
				args := len(d.Type.Params.List)
				switch {
				case d.Name.Name == "TestMain" && args == 1:
					mainFn = as + ".TestMain"
				case is("Test") && args == 1:
					tests = append(tests, fmt.Sprintf("{%q, %s.%s}", d.Name.Name, as, d.Name.Name))
				case is("Benchmark") && args == 1:
					benches = append(benches, fmt.Sprintf("{%q, %s.%s}", d.Name.Name, as, d.Name.Name))
				case is("Fuzz") && args == 1:
					fuzz = append(fuzz, fmt.Sprintf("{%q, %s.%s}", d.Name.Name, as, d.Name.Name))
				case is("Example") && args == 0 && d.Body != nil:
					var last string
					for _, c := range read(n).f.Comments {
						if c.Pos() > d.Body.Pos() && c.End() < d.Body.End() {
							last = c.Text()
						}
					}
					t := strings.TrimSpace(last)
					low := strings.ToLower(t)
					order := strings.HasPrefix(low, "unordered output:")
					if order || strings.HasPrefix(low, "output:") {
						t = strings.TrimSpace(t[strings.Index(t, ":")+1:])
						if t != "" {
							t += "\n"
						}
						examples = append(examples, fmt.Sprintf("{%q, %s.%s, %q, %v}", d.Name.Name, as, d.Name.Name, t, order))
					}
				}
			}
		}
	}
	scan(inside, "_test")
	scan(outside, "_xtest")
	add(m, p, append(append([]string{}, files...), inside...), nil)
	used := map[string]bool{}
	for _, l := range [][]string{tests, benches, fuzz, examples} {
		for _, t := range l {
			used[t[strings.Index(t, ", ")+2:strings.Index(t, ".")]] = true
		}
	}
	if i := strings.Index(mainFn, "."); i > 0 {
		used[mainFn[:i]] = true
	}
	mp := map[string]string{"_idle/test": p}
	src := "package main\nimport (\n\"os\"\n\"testing\"\n\"testing/internal/testdeps\"\n"
	imp := func(as string, p string) {
		if !used[as] {
			as = "_"
		}
		src += as + " \"" + p + "\"\n"
	}
	if len(files)+len(inside) > 0 {
		imp("_test", "_idle/test")
	}
	if len(outside) > 0 {
		add(m, p+"_test", outside, map[string]string{p: p})
		mp["_idle/xtest"] = p + "_test"
		imp("_xtest", "_idle/xtest")
	}
	src += ")\nvar tests = []testing.InternalTest{" + strings.Join(tests, ", ") + "}\nvar benchmarks = []testing.InternalBenchmark{" + strings.Join(benches, ", ") +
		"}\nvar fuzzTargets = []testing.InternalFuzzTarget{" + strings.Join(fuzz, ", ") + "}\nvar examples = []testing.InternalExample{" + strings.Join(examples, ", ") +
		"}\nfunc init() { testdeps.ImportPath = " + fmt.Sprintf("%q", p) + " }\nfunc main() {\nm := testing.MainStart(testdeps.TestDeps{}, tests, benchmarks, fuzzTargets, examples)\n"
	if mainFn != "" {
		src += mainFn + "(m)\nos.Exit(int(reflect.ValueOf(m).Elem().FieldByName(\"exitCode\").Int()))\n}\n"
		src = strings.Replace(src, "\"os\"\n", "\"os\"\n\"reflect\"\n", 1)
		std["reflect"] = true
	} else {
		src += "os.Exit(m.Run())\n}\n"
	}
	plan.Gen["_testmain.go"] = src
	for _, i := range []string{"os", "testing", "testing/internal/testdeps"} {
		std[i] = true
	}
	plan.Pkgs = append(plan.Pkgs, &Pkg{Path: "main", Files: []string{"_testmain.go"}, Imports: []string{"os", "reflect", "testing", "testing/internal/testdeps", "_idle/test", "_idle/xtest"},
		Map: mp, Lang: "go1.26"})
}
