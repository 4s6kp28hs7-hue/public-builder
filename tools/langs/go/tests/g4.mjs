// node tools/langs/go/tests/g4.mjs <lab>: a big program with a lot of the standard library; sizes and times
import { run, show, line } from '../../test.mjs';
const r = async (t, o, f, d = '', a = [], c = []) => { console.log('=== ' + t); const x = await run({ lang: 'go', args: [], ...o }, f, d, a, c); show(x); return x; };
const big = `package main

import (
	"bytes"
	"compress/gzip"
	"container/heap"
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/csv"
	"encoding/hex"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"html/template"
	"image"
	"image/png"
	"io"
	"log"
	"log/slog"
	"maps"
	"math/big"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"text/tabwriter"
	"time"
)

type H []int

func (h H) Len() int           { return len(h) }
func (h H) Less(i, j int) bool { return h[i] < h[j] }
func (h H) Swap(i, j int)      { h[i], h[j] = h[j], h[i] }
func (h *H) Push(x any)        { *h = append(*h, x.(int)) }
func (h *H) Pop() any          { o := *h; x := o[len(o)-1]; *h = o[:len(o)-1]; return x }

type U struct {
	Nome string   \`json:"nome" xml:"n,attr"\`
	Voti []int    \`json:"voti"\`
}

func main() {
	log.SetFlags(0)
	h := &H{5, 2, 8}
	heap.Init(h)
	heap.Push(h, 1)
	fmt.Println(heap.Pop(h))
	b, _ := json.Marshal(U{"Ada", []int{1, 2}})
	var u U
	json.Unmarshal(b, &u)
	fmt.Println(string(b), u)
	x, _ := xml.Marshal(u)
	fmt.Println(string(x))
	fmt.Println(hex.EncodeToString(sha256.New().Sum(nil))[:16])
	f := big.NewInt(1)
	for i := int64(1); i <= 30; i++ {
		f.Mul(f, big.NewInt(i))
	}
	fmt.Println(f)
	template.Must(template.New("x").Parse("<b>{{.Nome}}</b>\\n")).Execute(os.Stdout, U{Nome: "<x>"})
	fmt.Println(regexp.MustCompile(\`(\\w+)@(\\w+)\`).ReplaceAllString("a@b c@d", "$2.$1"))
	rec, _ := csv.NewReader(strings.NewReader("a,b\\n1,2\\n")).ReadAll()
	fmt.Println(rec, slices.Sorted(maps.Keys(map[string]int{"z": 1, "a": 2})))
	var z bytes.Buffer
	g := gzip.NewWriter(&z)
	g.Write(bytes.Repeat([]byte("ciao"), 1000))
	g.Close()
	rd, _ := gzip.NewReader(&z)
	all, _ := io.ReadAll(rd)
	fmt.Println(len(all))
	img := image.NewRGBA(image.Rect(0, 0, 4, 4))
	w, _ := os.Create("a.png")
	png.Encode(w, img)
	w.Close()
	st, _ := os.Stat("a.png")
	fmt.Println(st.Name(), st.Size() > 50)
	filepath.WalkDir(".", func(p string, d os.DirEntry, err error) error { fmt.Println("·", p, d.IsDir()); return err })
	rr := httptest.NewRecorder()
	http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, r.URL.Path) }).ServeHTTP(rr, httptest.NewRequest("GET", "/ciao", nil))
	fmt.Println(rr.Body.String())
	_, err := http.Get("http://example.com")
	fmt.Println(err)
	q, _ := url.Parse("http://a/b?c=1")
	fmt.Println(q.Query())
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Millisecond)
	defer cancel()
	select {
	case <-ctx.Done():
		fmt.Println(ctx.Err(), errors.Is(ctx.Err(), context.DeadlineExceeded))
	case <-time.After(time.Second):
	}
	var mu sync.Mutex
	var wg sync.WaitGroup
	n := 0
	for range 1000 {
		wg.Go(func() { mu.Lock(); n++; mu.Unlock() })
	}
	wg.Wait()
	fmt.Println(n, rand.IntN(10) < 10)
	tw := tabwriter.NewWriter(os.Stdout, 0, 0, 1, '.', 0)
	fmt.Fprintln(tw, "a\\tb\\tc")
	tw.Flush()
	slog.New(slog.NewTextHandler(os.Stdout, &slog.HandlerOptions{ReplaceAttr: func(g []string, a slog.Attr) slog.Attr { if a.Key == "time" { return slog.Attr{} }; return a }})).Info("x", "k", 1)
	_, err = sql.Open("nope", "")
	log.Println(err)
}
`;
await r('big', { file: 'main.go' }, { 'main.go': big });
await r('big, debug', { file: 'main.go', debug: { bps: { 'main.go': [58] }, first: false } }, { 'main.go': big }, '', [], ['eval:json.Marshal(u)', 'continue']);
const speed = 'package main\n\nimport (\n\t"fmt"\n\t"time"\n)\n\nfunc fib(n int) int {\n\tif n < 2 {\n\t\treturn n\n\t}\n\treturn fib(n-1) + fib(n-2)\n}\n\nfunc main() {\n\tt := time.Now()\n\tfmt.Println(fib(35), time.Since(t))\n\tt = time.Now()\n\tm := map[int]int{}\n\tfor i := 0; i < 1000000; i++ {\n\t\tm[i%1000] += i\n\t}\n\tfmt.Println(len(m), time.Since(t))\n\tt = time.Now()\n\tl := [][]byte{}\n\tfor i := 0; i < 200; i++ {\n\t\tl = append(l, make([]byte, 1<<20))\n\t}\n\tfmt.Println(len(l), time.Since(t))\n\tt = time.Now()\n\tfor i := 0; i < 20000; i++ {\n\t\tfmt.Println("riga", i)\n\t}\n\tfmt.Println(time.Since(t))\n}\n';
const s = await run({ lang: 'go', args: [], file: 'a.go' }, { 'a.go': speed }); console.log(s.out.filter(x => !/^riga/.test(x[1])), s.ms);
process.exit(0);
