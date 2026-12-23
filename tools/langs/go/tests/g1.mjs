// node tools/langs/go/tests/g1.mjs <lab>: programs, errors, tests
import { run, show } from '../../test.mjs';
import fs from 'fs';
const r = async (t, o, f, d = '', a = []) => { console.log('=== ' + t); const x = await run({ lang: 'go', args: [], ...o }, f, d, a); show(x); return x; };
const hello = `package main

import "fmt"

type P struct {
	X, Y int
	N    string
}

func main() {
	fmt.Println("ciao", P{1, 2, "q"})
	ch := make(chan int)
	go func() { ch <- 42 }()
	fmt.Println(<-ch)
}
`;
await r('hello', { file: 'main.go' }, { 'main.go': hello });
await r('again', { file: 'main.go' }, { 'main.go': hello });
await r('errors', { file: 'main.go' }, { 'main.go': 'package main\n\nimport ("fmt"; "os")\n\nfunc main() {\n\tx := 1\n\tvar s string = 3\n\tfmt.Println(s)\n}\n' });
await r('syntax', { file: 'main.go' }, { 'main.go': 'package main\n\nfunc main() {\n\tx := \n}\n' });
await r('panic', { file: 'main.go' }, { 'es/main.go': 'package main\n\nimport "fmt"\n\nfunc f(a []int, i int) int {\n\treturn a[i]\n}\n\nfunc main() {\n\tfmt.Println("a")\n\tfmt.Println(f([]int{1,2,3}, 5))\n}\n' }, 'es');
await r('input', { file: 'main.go' }, { 'main.go': 'package main\n\nimport ("bufio"; "fmt"; "os"; "time"; "strings")\n\nfunc main() {\n\tfmt.Print("Nome: ")\n\tr := bufio.NewReader(os.Stdin)\n\tn, _ := r.ReadString(\'\\n\')\n\tfmt.Print("Eta: ")\n\tvar e int\n\tfmt.Fscan(r, &e)\n\tfmt.Println(strings.TrimSpace(n), e+1)\n\tfmt.Println(time.Date(2026,7,1,12,0,0,0,time.UTC).Local(), time.Date(2026,12,1,12,0,0,0,time.Local))\n\tt := time.Now(); time.Sleep(50*time.Millisecond); fmt.Println(time.Since(t) > 49*time.Millisecond)\n\tos.WriteFile("out.txt", []byte("scritto"), 0644)\n\tb, err := os.ReadFile("dati.txt"); fmt.Println(string(b), err)\n\td, _ := os.MkdirTemp("", "x"); fmt.Println(d != "")\n\tfmt.Println(os.Getwd())\n\tos.Exit(3)\n}\n', 'dati.txt': 'èccomi' }, '', ['Ada', '36']).then(x => (()=>{try{console.log(x.read('out.txt'))}catch(e){console.log('no out.txt')}})());
await r('module', { file: 'main.go' }, { 'p/go.mod': 'module prova\n\ngo 1.22\n', 'p/main.go': 'package main\n\nimport ("fmt"; "prova/geo")\n\nfunc main() { fmt.Println(geo.Area(3), aiuto()) }\n', 'p/b.go': 'package main\n\nfunc aiuto() int { return 7 }\n', 'p/geo/g.go': 'package geo\n\nimport "math"\n\nfunc Area(r float64) float64 { return math.Pi*r*r }\n' }, 'p');
await r('exercises', { file: 'a.go' }, { 'a.go': 'package main\nfunc main() { println2(S{3}.T()) }\n', 'b.go': 'package main\nfunc main() { }\n', 'c.go': 'package main\nimport "fmt"\nfunc println2(x int) { fmt.Println(x) }\n', 'd.go': 'package main\ntype S struct{n int}\n', 'e.go': 'package main\nfunc (s S) T() int { return s.n }\n', 'f.go': 'package main\ntype S struct{ altro string }\nvar q = 1\n' });
await r('missing', { file: 'a.go' }, { 'a.go': 'package main\nimport ("github.com/x/y"; "fmtt"; "C")\nfunc main() { }\n' });
await r('deep', { file: 'a.go' }, { 'a.go': 'package main\nimport "fmt"\nfunc r(n int) int { if n == 0 { return 0 }; return 1 + r(n-1) }\nfunc main() { fmt.Println(r(10000), r(500000)) }\n' });
await r('endless', { file: 'a.go' }, { 'a.go': 'package main\nfunc r(n int) int { return 1 + r(n+1) }\nfunc main() { println(r(1)) }\n' }).then(x => 0);
await r('deadlock', { file: 'a.go' }, { 'a.go': 'package main\nfunc main() {\n\tc := make(chan int)\n\tc <- 1\n}\n' });
const calc = { 'go.mod': 'module calc\n\ngo 1.26\n', 'calc.go': 'package calc\n\nfunc Add(a, b int) int { return a + b }\nfunc Bad(a int) int { return a }\n', 'calc_test.go': 'package calc\n\nimport ("testing"; "fmt")\n\nfunc TestAdd(t *testing.T) {\n\tif Add(1, 2) != 3 {\n\t\tt.Fatal("no")\n\t}\n}\n\nfunc TestBad(t *testing.T) {\n\tt.Run("sub", func(t *testing.T) {\n\t\tif g := Bad(2); g != 4 {\n\t\t\tt.Errorf("Bad(2) = %d, want 4", g)\n\t\t}\n\t})\n}\n\nfunc ExampleAdd() {\n\tfmt.Println(Add(2, 2))\n\t// Output: 4\n}\n', 'x_test.go': 'package calc_test\n\nimport ("testing"; "calc")\n\nfunc TestX(t *testing.T) { t.Log(calc.Add(1,1)) }\n' };
await r('test -v', { file: 'calc_test.go', args: ['-v'] }, calc);
await r('test ok', { file: '', mode: 'test', args: ['-run', 'Add|X'] }, calc);
await r('check', { file: 'calc.go', check: true, mode: 'run' }, { 'calc.go': 'package main\nfunc main() {}\n' });
await r('fmt', { mode: 'fmt', files: ['a.go'], write: true, file: '' }, { 'a.go': 'package main\nfunc main( ){\nx:=1\n_=x}\n' }).then(x => (()=>{try{console.log(x.read('a.go'))}catch(e){}})());
process.exit(0);
