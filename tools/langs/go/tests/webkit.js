class TextDecoder { decode(b){ let s=''; if(b.buffer===undefined) b=new Uint8Array(b); for(let i=0;i<b.length;i+=8192) s+=String.fromCharCode.apply(null,b.subarray(i,i+8192)); try{ return decodeURIComponent(escape(s)); }catch(e){ return s; } } }
class TextEncoder { encode(s){ s=unescape(encodeURIComponent(s)); const b=new Uint8Array(s.length); for(let i=0;i<s.length;i++) b[i]=s.charCodeAt(i); return b; } }
var crypto={getRandomValues(b){for(let i=0;i<b.length;i++)b[i]=Math.random()*256;return b;}}, window=globalThis;
if(typeof performance==='undefined') var performance={now:preciseTime?()=>preciseTime()*1000:Date.now};
const rd=p=>new Uint8Array(readFile(p,'binary'));
load('/home/claude/idle-pro/tools/langs/go.part.js');
const T=()=>performance.now(); 
(async()=>{ try{
 const L='/home/claude/lab/'; let t=T(); const lap=n=>{print(n,Math.round(T()-t)+' ms');t=T();};
 const C=await WebAssembly.compile(rd(L+'jsc/compile.wasm')); lap('compile.wasm ready'); const K=await WebAssembly.compile(rd(L+'jsc/link.wasm')); lap('link.wasm ready');
 const deps=JSON.parse(readFile(L+'jsc/deps.json'));
 const prog=`package main
import ("fmt";"time")
func r(n int) int { if n == 0 { return 0 }; return 1 + r(n-1) }
func fib(n int) int { if n < 2 { return n }; return fib(n-1)+fib(n-2) }
type T struct { l, r *T; v int }
func (t *T) add(v int) *T { if t == nil { return &T{v: v} }; if v < t.v { t.l = t.l.add(v) } else { t.r = t.r.add(v) }; return t }
func (t *T) sum() int { if t == nil { return 0 }; return t.l.sum() + t.v + t.r.sum() }
func main() { fmt.Println("ciao", r(1000)); fmt.Println(r(10000)); fmt.Println(r(300000))
 for i := 0; i < 5; i++ { fmt.Println(r(20000+i)) }
 var t *T; for i := 0; i < 3000; i++ { t = t.add(i) }; fmt.Println(t.sum())
 s := time.Now(); fmt.Println(fib(32), time.Since(s)) }
`;
 for (const [name,src] of [['prog',prog],['prog2',prog+'//x']]) {
 const f=new Map(); const cl=goClosure({deps},['fmt','time','runtime']);
 const cfg=[...cl].map(p=>'packagefile '+p+'=/std/'+p+'.a').join('\n')+'\n'; for(const p of cl) f.set('/std/'+p+'.a', rd(p==='runtime'&&!globalThis.PLAIN?L+'jsc/runtime.a':L+'std126/'+p+'.a'));
 f.set('/o/cfg',new TextEncoder().encode(cfg)); f.set('/w/a.go',new TextEncoder().encode(src)); lap('files');
 let r=await goTool(C,['compile','-o','/o/1.a','-p','main','-complete','-dwarf=false','-c=1','-trimpath','/w=>.','-importcfg','/o/cfg','-pack','/w/a.go'],f); lap('compile '+r.code+' '+r.text+' '+r.memory/1e6);
 f.set('/o/cfg',new TextEncoder().encode(cfg+'packagefile main=/o/1.a\n'));
 r=await goTool(K,['link','-o','/o/a.wasm','-importcfg','/o/cfg','-s','-w','/o/1.a'],f); lap('link '+r.code+' '+r.text+' '+r.memory/1e6);
 const A=await WebAssembly.compile(f.get('/o/a.wasm')); r=await goTool(A,['a'],new Map()); print(r.text.slice(0,600)); lap('run '+r.code); }
 }catch(e){print('ERR',e,e.stack);} })();
