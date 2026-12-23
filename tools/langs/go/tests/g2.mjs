// node tools/langs/go/tests/g2.mjs <lab>: the debugger
import { run, show, line } from '../../test.mjs';
const r = async (t, o, f, d, bps, cmds, a = []) => { console.log('=== ' + t); const x = await run({ lang: 'go', args: [], debug: { bps, first: !Object.keys(bps).length }, ...o }, f, d, a, cmds); x.pauses.forEach(p => console.log('  » ' + (p.thread > 1 ? 'g' + p.thread + ' ' : '') + line(p))); show(x); return x; };
const a = `package main

import (
	"fmt"
	"strings"
)

type P struct {
	X, y int
	Name string
	next *P
}

func (p *P) Move(dx int) { p.X += dx }
func (p P) norm() int    { return p.X*p.X + p.y*p.y }

var total = 10

const K = 4

func fib(n int) int {
	if n < 2 {
		return n
	}
	return fib(n-1) + fib(n-2)
}

func main() {
	p := P{1, 2, "a", nil}
	p.next = &p
	m := map[string]int{"b": 2, "a": 1}
	for i := 0; i < 3; i++ {
		total += i
		p.Move(i)
	}
	for k, v := range []string{"x", "y"} {
		fmt.Println(k, v)
	}
	if total > 100 {
		fmt.Println("no")
	} else if total > 5 {
		fmt.Println(strings.ToUpper("ok"), m)
	}
	var e error = fmt.Errorf("male")
	s := []int{1, 2, 3}
	f := func(x int) int {
		return x * total
	}
	fmt.Println(fib(5), f(2), e, s)
}
`;
await r('steps', { file: 'a.go' }, { 'a.go': a }, '', {}, Array(24).fill('over'));
await r('into + eval', { file: 'a.go' }, { 'a.go': a }, '', { 'a.go': [44] }, ['watches:["p.X","total*2","zz","len(s)"]', 'eval:p.norm()', 'eval:p.X = 40', 'eval:p.norm() + K', 'eval:total += 5', 'eval:fib(10)', 'eval:strings.Repeat("ab", 3)', 'eval:m["a"]', 'eval:m["q"] = 7', 'eval:m', 'eval:P{X: 3}', 'eval:e.Error()', 'eval:1/0', 'eval:s[7]', 'eval:s[1:]', 'eval:append(s, 4, 5)', 'eval:float64(total)/2', 'eval:p.next.Name == "a" && !false', 'eval:p.Move(1)', 'eval:p', 'over', 'over', 'over', 'into', 'into', 'out', 'back', 'back', 'over', 'continue']);
await r('long loop', { file: 'b.go' }, { 'b.go': 'package main\n\nimport "fmt"\n\nfunc g(n int) int {\n\ts := 0\n\tfor i := 0; i < n; i++ {\n\t\ts += i\n\t}\n\treturn s\n}\n\nfunc main() {\n\tx := g(3000000)\n\tfmt.Println(x)\n\ty := x + 1\n\tfmt.Println(y)\n}\n' }, '', {}, ['over', 'over', 'over', 'continue']);
await r('long loop, bp', { file: 'b.go' }, { 'b.go': 'package main\n\nimport "fmt"\n\nfunc main() {\n\ts := 0\n\tfor i := range 3000000 {\n\t\ts += i\n\t\tif i == 2500000 {\n\t\t\ts++\n\t\t}\n\t}\n\tfmt.Println(s)\n}\n' }, '', { 'b.go': [10] }, ['over', 'continue']);
await r('goroutines', { file: 'c/c.go' }, { 'c/c.go': 'package main\n\nimport (\n\t"fmt"\n\t"sync"\n)\n\nfunc lavora(id int, wg *sync.WaitGroup, c chan<- int) {\n\tdefer wg.Done()\n\tx := id * 2\n\tc <- x\n}\n\nfunc main() {\n\tvar wg sync.WaitGroup\n\tc := make(chan int, 3)\n\tfor i := 1; i <= 3; i++ {\n\t\twg.Add(1)\n\t\tgo lavora(i, &wg, c)\n\t}\n\twg.Wait()\n\tclose(c)\n\tt := 0\n\tfor v := range c {\n\t\tt += v\n\t}\n\tfmt.Println(t)\n}\n' }, '', { 'c/c.go': [11] }, ['continue', 'over', 'over', 'over', 'continue']);
await r('package, generic, panic', { file: 'main.go' }, { 'p/go.mod': 'module p\n\ngo 1.22\n', 'p/geo/g.go': 'package geo\n\ntype N interface{ ~int | ~float64 }\n\nvar chiamate int\n\nfunc Max[T N](l []T) T {\n\tm := l[0]\n\tfor _, x := range l {\n\t\tif x > m {\n\t\t\tm = x\n\t\t}\n\t}\n\tchiamate++\n\treturn m\n}\n', 'p/main.go': 'package main\n\nimport (\n\t"fmt"\n\t"p/geo"\n)\n\nfunc main() {\n\tfmt.Println(geo.Max([]int{1, 5, 2}))\n\tvar z *int\n\tswitch y := any(z).(type) {\n\tcase *int:\n\t\tfmt.Println(*y)\n\t}\n}\n' }, 'p', { 'p/geo/g.go': [14] }, ['eval:chiamate', 'over', 'over', 'over', 'over', 'over']);
await r('errors', { file: 'a.go' }, { 'a.go': 'package main\nfunc main() {\n\tx := 1\n}\n' }, '', { 'a.go': [3] }, []);
await r('input, stop', { file: 'a.go' }, { 'a.go': 'package main\n\nimport "fmt"\n\nfunc main() {\n\tvar n int\n\tfmt.Print("n? ")\n\tfmt.Scan(&n)\n\tfmt.Println(n)\n\tfmt.Println("mai")\n}\n' }, '', { 'a.go': [9] }, ['eval:n', 'over', 'stop'], ['12']);
await r('test', { file: 'a_test.go', args: ['-v'] }, { 'a.go': 'package a\n\nfunc A(x int) int {\n\treturn x + 1\n}\n', 'a_test.go': 'package a\n\nimport "testing"\n\nfunc TestA(t *testing.T) {\n\tif A(1) != 2 {\n\t\tt.Fatal("x")\n\t}\n}\n' }, '', { 'a.go': [4] }, ['over', 'over', 'continue']);
const deep = 'package main\n\nfunc prof(n int) int {\n\tif n == 0 {\n\t\treturn 0\n\t}\n\treturn 1 + prof(n-1)\n}\n\nfunc main() {\n\tprintln("via")\n\tprintln(prof(10000), prof(300000))\n}\n';
for (const [b, c] of [[11, ['continue']], [11, ['over', 'back', 'continue']], [13, []]]) await r('deep recursion ' + b, { file: 'a.go' }, { 'a.go': deep }, '', { 'a.go': [b] }, c);
// the garbage collector starts while the calls are nested
const gc = 'package main\n\nimport "fmt"\n\nvar keep [64][]byte\n\nfunc prof(n int) int {\n\tkeep[n%64] = make([]byte, 5000)\n\tif n == 0 {\n\t\treturn 0\n\t}\n\treturn 1 + prof(n-1)\n}\n\nfunc main() {\n\tfmt.Println(prof(10000), prof(200000))\n}\n';
console.log('=== deep recursion with memory'); show(await run({ lang: 'go', args: [], file: 'a.go' }, { 'a.go': gc }));
process.exit(0);
