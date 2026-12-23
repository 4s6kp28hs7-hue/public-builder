// C and C++ in the debugger: node c1.mjs <lab> <@yowasp/clang> <__idle_eh> [name] (see ../../web.mjs)
const { run, show, line, close } = await import('../../web.mjs'), { build } = await import('./build.mjs');
const only = process.argv[5];
const D = async (n, f, main, bps, cmds, o = {}) => {
  if (only && !n.includes(only)) return; console.log('== ' + n);
  const src = Object.keys(f).filter(x => /\.(c|cpp)$/.test(x)), b = await build(process.argv[3], process.argv[4], f, src);
  if (!b.wasm) { console.log(b.diag); return; }
  const r = await run({ wasm: Buffer.from(b.wasm).toString('base64'), file: main, debug: { bps, first: !Object.keys(bps).length } }, f, '', o.in || [], cmds);
  r.pauses.forEach(p => console.log('  @ ' + (o.short ? `${p.file}:${p.line} ${p.func} ${p.stack.map(x => x[0] + ':' + x[1]).join(' < ')}` + (p.eval ? ' eval ' + JSON.stringify(p.eval) : '') : line(p)))); show(r); return r;
};
await D('steps', { 'a.cpp': `#include <iostream>
#include "geo.h"
static int g = 5;
int add(int a, int b) {
  int c = a + b;
  return c;
}
int one() { return 1; }
int main() {
  int t = 0;
  for (int i = 0; i < 3; i++)
    t += add(i, i);
  auto f = [&](int k) { return k + t; };
  std::cout << f(2) << one() + one() << "\\n";
  Circle c(2);
  std::cout << c.area() << std::endl;
  while (t > 4) t--;
  g++;
  if (t) return 0;
}
`, 'geo.h': `struct Shape { virtual double area() const = 0; int id = 7; };
struct Circle : Shape { double r; Circle(double x) : r(x) {} double area() const override; };
`, 'geo.cpp': `#include "geo.h"
double Circle::area() const {
  double p = 3.14159;
  return p * r * r;
}
` }, 'a.cpp', {}, Array(60).fill('into'));
await D('values', { 'a.cpp': `#include <bits/stdc++.h>
using namespace std;
enum Color { Red, Green = 5 }; enum class E : unsigned char { A = 1, B };
struct P { int x; double y; string n; unsigned f : 3, h : 5; Color c; };
template <class T> struct Box { T v; T get() { return v; } };
struct Node { int v; Node* next; };
union U { int i; float f; };
namespace app { int counter = 3; const char* title = "ciao"; }
int main() {
  vector<int> v{1,2,3}; vector<string> vs{"a","una stringa molto lunga che va nello heap"}; vector<bool> vb{true,false,true};
  map<string,int> m{{"z",1},{"b",2},{"c",3}}; set<int> s{3,1,2}; unordered_map<string,double> um{{"k",1.5}}; unordered_set<int> us{4};
  P p{1, 2.5, "hello", 5, 17, Green}; pair<int,string> pr{1,"x"}; tuple<int,char,double> tu{1,'c',2.5};
  optional<int> o1, o2 = 4; unique_ptr<P> up = make_unique<P>(p); shared_ptr<int> sp = make_shared<int>(9); auto sp2 = sp;
  list<int> li{1,2}; deque<int> dq{5,6,7}; dq.push_front(4); stack<int> st; st.push(1); st.push(2); queue<int> qu; qu.push(8); priority_queue<int> pq; pq.push(3); pq.push(9);
  array<int,3> ar{7,8,9}; int raw[2][3] = {{1,2,3},{4,5,6}}; char buf[10] = "abc"; const char* cs = "ciao è"; string_view sv = "vista";
  Node b{2,nullptr}, a{1,&b}; Node* pa = &a; int& ref = p.x; U u; u.i = 1; Box<double> bx{1.25};
  long long ll = 9007199254740993LL; unsigned char uc = 200; char ch = '\\n'; float fl = 0.1f; double nan_ = NAN; bool bo = true; E e = E::B; unsigned un = 4000000000u; long double ld = 1.5L; wchar_t wc = L'è';
  function<int(int)> fn = [](int q) { return q; }; void* vp = &a; int (*fp)(int, char**) = nullptr; multimap<int,int> mm{{1,2},{1,3}}; vector<vector<int>> vv{{1},{2,3}}; vector<P> vp2{p}; map<int,vector<string>> mv{{1,{"q"}}};
  atomic<int> at{5}; string empty; auto it = v.begin(); forward_list<int> fw{1,2}; istringstream iss("1 2"); chrono::seconds sec{5};
  puts("fine");
  return bx.get() > 1 ? 0 : 1;
}
` }, 'a.cpp', { 'a.cpp': [21] }, ['eval:v[1] + p.x * 2', 'eval:p.n + "!"', 'eval:m["b"]', 'eval:m["nope"]', 'eval:v.size()', 'eval:pa->next->v', 'eval:*pa', 'eval:&a', 'eval:raw[1][2]', 'eval:p.y = 7.5', 'eval:p.n = "ciao"', 'eval:v[0] = 42', 'eval:p.x++', 'eval:7 / 2', 'eval:7 / 2.0', 'eval:(double)7 / 2', 'eval:un + 1000000000', 'eval:*sp', 'eval:up->n', 'eval:app::counter', 'eval:counter', 'eval:p.c == Green', 'eval:bx.get()', 'eval:foo', 'eval:1 +', 'eval:v[9]', 'eval:buf[0]', "eval:ch == '\\n'", 'eval:it', 'eval:*it', 'eval:st.top()', 'eval:cs[1]', 'eval:ll', 'eval:p', 'eval:sv.size() > 3 && !o1.has_value()', 'eval:v.back()', 'eval:1 ? 2 : 3', 'eval:~0', 'eval:-7 % 3']);
await D('c', { 'a.c': `#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct { char name[20]; int age; float w[2]; } Person;
static int fact(int n) {
  if (n <= 1)
    return 1;
  return n * fact(n - 1);
}
int main(int argc, char** argv) {
  Person p = { "Ada", 36, { 1.5f, 2 } };
  Person* q = malloc(sizeof *q);
  *q = p;
  q->age += 1;
  printf("%d %d\\n", q->age, fact(4));
  int n;
  scanf("%d", &n);
  printf("%d\\n", n * 2);
  free(q);
  int* z = NULL;
  return 0;
}
` }, 'a.c', { 'a.c': [7, 18] }, ['eval:n', 'out', 'out', 'eval:q', 'watches:["n * 2","q->name"]', 'over', 'back', 'over', 'continue'], { in: ['21'] });
await D('exceptions and stack', { 'a.cpp': `#include <iostream>
#include <vector>
#include <stdexcept>
#include <algorithm>
int f(int n) {
  if (n == 0)
    throw std::runtime_error("giu");
  return f(n - 1) + 1;
}
int k(int x) { return x; }
int big(int x) { int a[50]; a[0] = x; return a[0]; }
struct R { ~R() { k(5); } };
int main() {
  try { R r; f(3); } catch (const std::exception& e) {
    std::cout << e.what() << "\\n";
  }
  int s = k(1) + big(2) + k(3) + big(4);
  std::vector<int> v{3, 1, 2};
  std::sort(v.begin(), v.end(), [](int a, int b) { return a > b; });
  std::cout << s << v[0] << "\\n";
}
` }, 'a.cpp', { 'a.cpp': [7, 10, 11, 15, 19] }, [], { short: true });
await D('fast, crash', { 'a.cpp': `#include <cstdio>
int main() {
  long long t = 0;
  for (int i = 0; i < 20000000; i++) t += i % 3;
  printf("%lld\\n", t);
  int d = 0;
  printf("%d\\n", 5 / d);
}
` }, 'a.cpp', { 'a.cpp': [3, 5] }, ['continue', 'continue']);
await D('stop', { 'a.c': `int main() { int a = 1;\n  a++;\n  return a; }` }, 'a.c', {}, ['stop']);
await close(); process.exit(0);
