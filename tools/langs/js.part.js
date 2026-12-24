// --- JavaScript and TypeScript in the debugger. The program runs with runJS of the page, like with Run; before, every module
// is read with the compiler of TypeScript (it's in the app) and calls are written in its text, always on the same line:
//     $d(12)&&$s($e=>eval($e));x=f(x);                       before a statement: $d says if the debugger wants to know
//     let $f3=$i(3);try{ … }finally{$o($f3)}                 around a function: the call stack
// $w, $b and $l follow await and yield (like Wait, Back and Leave of C#). For TypeScript the text is the JavaScript made by
// tsc, and the lines are the ones of the .ts (r.maps).
class JsInstrument {
  constructor(ts, file, text, map, all, imports) {
    this.imports = imports;                  // TypeScript: what the .ts imports (jsImports)
    this.ts = ts; this.file = file; this.map = map; this.all = all;        // all: the stops of the program
    this.src = ts.createSourceFile(file, text, ts.ScriptTarget.ES2023, true, ts.ScriptKind.JS);
    this.text = text; this.edits = []; this.order = 0;
  }
  // at the same place: what closes comes first (the inner ones before), then what opens (the outer ones before)
  add(at, text, end) { this.order++; this.edits.push([at, end ? this.order - 1e9 : this.order, text]); }
  run() {
    if (this.src.parseDiagnostics && this.src.parseDiagnostics.length) return this.text;      // the page tells the error
    const f = { id: this.all.funcs++, name: '(module)', node: this.src };
    const last = this.src.statements.length ? this.src.statements[this.src.statements.length - 1].end : 0;
    if (last && !this.only(this.src.statements)) {
      this.add(this.after(this.src.statements), this.open(f, this.src.statements));
      this.list(this.src.statements, f);
      this.add(last, this.close(f), true);
    }
    this.edits.sort(function (a, b) { return a[0] - b[0] || a[1] - b[1]; });
    let out = '', p = 0;
    for (const e of this.edits) { out += this.text.slice(p, e[0]) + e[2]; p = e[0]; }
    return out + this.text.slice(p);
  }
  // a var with the name of a function of the same list can't go inside try { }: there the end of the function isn't told
  open(f, list) {
    const ts = this.ts, own = new Set(), vars = [];
    for (const s of list || []) {
      if (ts.isFunctionDeclaration(s) && s.name) own.add(s.name.text);
      else if (ts.isVariableStatement(s) && !(s.declarationList.flags & ts.NodeFlags.BlockScoped)) for (const d of s.declarationList.declarations) this.names(d.name, vars);
    }
    f.bare = vars.some(function (v) { return own.has(v); });
    return 'let $f' + f.id + '=$i(' + f.id + ');' + (f.bare ? '' : 'try{');
  }
  close(f) { return f.bare ? '' : ';}finally{$o($f' + f.id + ')}'; }
  only(list) { const ts = this.ts; return list.every(function (s) { return ts.isExpressionStatement(s) && ts.isStringLiteral(s.expression); }); }
  // where the statements start, after 'use strict'
  after(list) {
    let at = list.length ? this.start(list[0]) : list.pos;
    for (const s of list) { if (this.ts.isExpressionStatement(s) && this.ts.isStringLiteral(s.expression)) at = s.end; else break; }
    return at;
  }
  start(n) { return n.getStart(this.src); }
  list(l, f) {
    let first = true;
    for (const s of l) {
      if (first && this.ts.isExpressionStatement(s) && this.ts.isStringLiteral(s.expression)) continue;       // 'use strict'
      first = false;
      this.statement(s, f);
    }
  }
  names(b, out) {
    if (!b) return;
    if (this.ts.isIdentifier(b)) { if (b.text) out.push(b.text); return; }
    for (const e of b.elements || []) if (e.name) this.names(e.name, out);
  }
  // the variables that can be seen at a node: [the ones of the function, the ones of the functions around, the module's]
  visible(n, f) {
    const ts = this.ts, mine = [], outer = [], top = [], self = this, had = new Set();
    let to = mine;
    const put = function (l) { for (const x of l) if (!had.has(x)) { had.add(x); to.push(x); } };
    const block = function (list) {
      const l = [];
      for (const s of list) {
        if (ts.isVariableStatement(s)) for (const d of s.declarationList.declarations) self.names(d.name, l);
        else if (ts.isClassDeclaration(s) && s.name) l.push(s.name.text);
      }
      put(l);
    };
    // var inside the blocks of a function
    const vars = function (body) {
      const l = [];
      (function walk(x) {
        if (ts.isFunctionLike(x) || ts.isClassLike(x)) return;
        if (ts.isVariableDeclarationList(x) && !(x.flags & ts.NodeFlags.BlockScoped)) for (const d of x.declarations) self.names(d.name, l);
        ts.forEachChild(x, walk);
      })(body);
      put(l);
    };
    for (let x = n; x; x = x.parent) {
      if (ts.isSourceFile(x)) { if (f.node !== x) to = top; block(x.statements); vars2(x); break; }
      if (ts.isBlock(x)) block(x.statements);
      else if (ts.isCaseBlock(x)) for (const c of x.clauses) block(c.statements);
      else if ((ts.isForStatement(x) || ts.isForInStatement(x) || ts.isForOfStatement(x)) && x.initializer && ts.isVariableDeclarationList(x.initializer)) {
        const l = []; for (const d of x.initializer.declarations) this.names(d.name, l); put(l);
      } else if (ts.isCatchClause(x) && x.variableDeclaration) { const l = []; this.names(x.variableDeclaration.name, l); put(l); }
      else if (ts.isFunctionLike(x)) {
        const l = []; for (const p of x.parameters || []) this.names(p.name, l); put(l);
        if (x.body && ts.isBlock(x.body)) vars(x.body);
        to = outer;
      }
    }
    // the program says media, the JavaScript of tsc says voti_1.media
    const im = this.imports, alias = {};
    if (im) {
      for (const l of [mine, outer, top]) for (let i = l.length - 1; i >= 0; i--) if (im.hidden.has(l[i])) l.splice(i, 1);
      for (const n of Object.keys(im.names)) if (!had.has(n)) { to.push(n); alias[n] = im.names[n]; }
    }
    return [mine, outer, top, alias];
    function vars2(s) { for (const y of s.statements) if (!ts.isVariableStatement(y)) vars(y); }
  }
  // is there a "this" worth showing
  self(n) {
    const ts = this.ts;
    for (let x = n; x; x = x.parent) {
      if (ts.isArrowFunction(x)) continue;
      if (ts.isFunctionLike(x) || ts.isPropertyDeclaration(x) || (ts.isClassStaticBlockDeclaration && ts.isClassStaticBlockDeclaration(x))) return true;
    }
    return false;
  }
  stop(n, f) {
    const js = this.src.getLineAndCharacterOfPosition(this.start(n)).line + 1;
    const v = this.visible(n, f), id = this.all.stops.length;
    this.all.stops.push({ line: this.map ? this.map[js] || js : js, file: this.file, func: f.name, locals: v[0].concat(v[1]), globals: v[2], alias: v[3], self: this.self(n) });
    return '$d(' + id + ',$f' + f.id + ')&&$s($e=>eval($e))';
  }
  statement(s, f) {
    const ts = this.ts, k = ts.SyntaxKind;
    if (ts.isBlock(s)) { this.list(s.statements, f); return; }
    if (s.kind === k.EmptyStatement || ts.isImportDeclaration(s) || ts.isExportDeclaration(s)) return;
    if (ts.isFunctionDeclaration(s)) { this.func(s); return; }
    const alone = s.parent && !ts.isBlock(s.parent) && !ts.isSourceFile(s.parent) && !ts.isCaseOrDefaultClause(s.parent) && !ts.isLabeledStatement(s.parent)
      && !(ts.isClassStaticBlockDeclaration && ts.isClassStaticBlockDeclaration(s.parent));
    // a label stays next to its loop
    let at = s;
    while (at.parent && ts.isLabeledStatement(at.parent)) at = at.parent;
    if (ts.isLabeledStatement(s)) { this.statement(s.statement, f); return; }
    const outerAlone = at !== s && !ts.isBlock(at.parent) && !ts.isSourceFile(at.parent) && !ts.isCaseOrDefaultClause(at.parent);
    if (alone || outerAlone) this.add(this.start(at), '{');
    const cond = ts.isWhileStatement(s) || ts.isDoStatement(s) ? s.expression : ts.isForStatement(s) ? s.condition : null;
    const loop = ts.isWhileStatement(s) || ts.isDoStatement(s);
    if (!ts.isTryStatement(s) && !(loop && cond && cond.kind !== k.TrueKeyword)) this.add(this.start(at), this.stop(s, f) + ';');
    if (cond && cond.kind !== k.TrueKeyword) { this.add(this.start(cond), '(' + this.stop(cond, f) + ',('); this.addLate = cond; }
    if (ts.isIfStatement(s)) { this.inner(s.expression, f); this.statement(s.thenStatement, f); if (s.elseStatement) this.statement(s.elseStatement, f); }
    else if (loop) { this.inner(s.expression, f); this.statement(s.statement, f); }
    else if (ts.isForStatement(s)) { this.inner(s.initializer, f); this.inner(s.condition, f); this.inner(s.incrementor, f); this.statement(s.statement, f); }
    else if (ts.isForInStatement(s) || ts.isForOfStatement(s)) { this.inner(s.expression, f); this.statement(s.statement, f); }
    else if (ts.isSwitchStatement(s)) { this.inner(s.expression, f); for (const c of s.caseBlock.clauses) { this.inner(c.expression, f); this.list(c.statements, f); } }
    else if (ts.isTryStatement(s)) {
      this.list(s.tryBlock.statements, f);
      if (s.catchClause) this.list(s.catchClause.block.statements, f);
      if (s.finallyBlock) this.list(s.finallyBlock.statements, f);
    } else if (ts.isWithStatement(s)) { this.inner(s.expression, f); }
    else this.inner(s, f);
    if (cond && cond.kind !== k.TrueKeyword) this.add(cond.end, '))', true);
    if (alone || outerAlone) this.add(s.end, '}', true);
  }
  // the functions, classes, await and yield inside an expression
  inner(n, f) {
    if (!n) return;
    const ts = this.ts;
    if (ts.isFunctionLike(n)) { if (n.body) this.func(n); else ts.forEachChild(n, (c) => this.inner(c, f)); return; }
    if (ts.isClassLike(n)) {
      if (n.heritageClauses) for (const h of n.heritageClauses) this.inner(h, f);
      for (const m of n.members) {
        if (ts.isClassStaticBlockDeclaration && ts.isClassStaticBlockDeclaration(m)) {
          const g = { id: this.all.funcs++, name: 'static ' + (n.name ? n.name.text : 'class'), node: m };
          if (m.body.statements.length) {
            this.add(this.start(m.body) + 1, this.open(g)); this.list(m.body.statements, g); this.add(m.body.end - 1, this.close(g), true);
          }
        } else if (m.name && ts.isComputedPropertyName(m.name)) { this.inner(m.name.expression, f); this.member(m); }
        else this.member(m);
      }
      return;
    }
    if (ts.isAwaitExpression(n)) {
      this.add(this.start(n), '$b($f' + f.id + ','); this.add(this.start(n.expression), ' $w($f' + f.id + ',(');
      this.inner(n.expression, f);
      this.add(n.end, ')))', true);
      return;
    }
    if (ts.isYieldExpression(n) && !n.asteriskToken) {
      this.add(this.start(n), '$b($f' + f.id + ',');
      if (n.expression) { this.add(this.start(n.expression), ' $l($f' + f.id + ',('); this.inner(n.expression, f); this.add(n.end, ')))', true); }
      else this.add(n.end, ' $l($f' + f.id + '))', true);
      return;
    }
    ts.forEachChild(n, (c) => this.inner(c, f));
  }
  member(m) { if (this.ts.isPropertyDeclaration(m)) this.inner(m.initializer, { id: -1, node: m }); else if (m.body) this.func(m); }
  title(n) {
    const ts = this.ts, src = this.src, of = function (x) { return x ? x.getText(src) : ''; };
    const p = n.parent;
    if (ts.isConstructorDeclaration(n)) return (of(p.name) || 'class') + '.constructor';
    if (n.name) {
      const own = of(n.name);
      return p && ts.isClassLike(p) && p.name ? of(p.name) + '.' + own : own;
    }
    if (p && (ts.isVariableDeclaration(p) || ts.isPropertyAssignment(p) || ts.isPropertyDeclaration(p)) && p.initializer === n) return of(p.name);
    if (p && ts.isBinaryExpression(p) && p.right === n) return of(p.left).slice(0, 40);
    return '(anonymous)';
  }
  func(n) {
    const ts = this.ts, f = { id: this.all.funcs++, name: this.title(n), node: n };
    for (const p of n.parameters) if (p.initializer) this.params(p.initializer);
    if (ts.isBlock(n.body)) {
      const l = n.body.statements;
      if (this.only(l)) return;
      this.add(this.after(l), this.open(f, l));
      this.list(l, f);
      this.add(n.body.end - 1, this.close(f), true);
      return;
    }
    // x => value
    const e = n.body;
    this.add(this.start(e), '{' + this.open(f) + this.stop(e, f) + ';return (');
    this.inner(e, f);
    this.add(e.end, ')' + this.close(f) + '}', true);
  }
  // functions given as default values of the parameters
  params(n) { if (this.ts.isFunctionLike(n) && n.body) this.func(n); else this.ts.forEachChild(n, (c) => this.params(c)); }
}

// what the debugger shows of a value
function jsShow(v, depth) {
  const t = typeof v;
  if (v === null) return 'null';
  if (t === 'string') return JSON.stringify(v.length > 300 ? v.slice(0, 300) + '…' : v);
  if (t === 'bigint') return v + 'n';
  if (t === 'function') return /^class\b/.test(Function.prototype.toString.call(v)) ? 'class ' + v.name : 'ƒ ' + (v.name || '(anonymous)');
  if (t !== 'object') return String(v);
  const kind = Object.prototype.toString.call(v).slice(8, -1), d = depth || 0;
  const many = function (it, open, close, f) {
    let s = '', i = 0;
    for (const x of it) { if (i >= 100 || s.length > 600) { s += ', …'; break; } s += (i++ ? ', ' : '') + f(x); }
    return open + s + close;
  };
  try {
    if (kind === 'Error') return v.name + ': ' + v.message;
    if (kind === 'Date') return isNaN(v) ? 'Invalid Date' : v.toISOString();
    if (kind === 'RegExp') return String(v);
    if (kind !== 'Object' && /^(Async)?Generator$/.test(kind) || kind === 'Promise' || kind === 'WeakMap' || kind === 'WeakSet') return kind;
    if (d > 2) return Array.isArray(v) ? '[…]' : '{…}';
    const in1 = function (x) { return jsShow(x, d + 1); };
    if (Array.isArray(v)) { let i = 0; return many({ [Symbol.iterator]: function () { return { next: function () { return i < v.length ? { value: v[i++], done: false } : { done: true }; } }; } }, '[', ']', in1); }
    if (ArrayBuffer.isView(v) && v.length !== undefined) return many(v, kind + ' [', ']', in1);
    if (kind === 'Map') return many(v, 'Map(' + v.size + ') {', '}', function (p) { return in1(p[0]) + ' => ' + in1(p[1]); });
    if (kind === 'Set') return many(v, 'Set(' + v.size + ') {', '}', in1);
    const p = Object.getPrototypeOf(v), c = p && p.constructor && p.constructor.name;
    return many(Object.keys(v), (c && c !== 'Object' ? c + ' ' : '') + '{', '}', function (k) {
      const g = Object.getOwnPropertyDescriptor(v, k);
      return (/^[A-Za-z_$][\w$]*$/.test(k) ? k : JSON.stringify(k)) + ': ' + (g && g.get ? '(getter)' : in1(v[k]));
    });
  } catch (e) { return kind; }
}
function jsType(v) {
  if (v === null) return 'null';
  const t = typeof v;
  if (t !== 'object') return t;
  if (Array.isArray(v)) return 'Array';
  try { const p = Object.getPrototypeOf(v); return (p && p.constructor && p.constructor.name) || 'Object'; } catch (e) { return 'Object'; }
}

// A program whose debugger is in this page (JavaScript, C, C++): the calls written in it come here. all.stops: {line, file, func…}
class PageDebug {
  constructor(conf, all) {
    this.all = all; this.dir = ''; this.next = 'go';
    this.on = true; this.fast = false; this.raw = -1; this.want = null; this.busy = false;
    this.dbg = new Debugger(conf, this);
  }
  // what Debugger needs of a channel
  path(f) { return f; }
  flush() {}
  reply(s) { this.next = s; }
  // Tells the debugger where the program is. snapshot() → the state; work(expression) → [text, failed]
  talk(snapshot, work) {
    this.busy = true; this.fast = false;
    try {
      this.dbg.line(snapshot());
      while (this.next.startsWith('eval:')) {
        const src = this.next.slice(5);
        this.next = 'go';
        const r = work(src);
        this.dbg.value([r[0], r[1], r[1] ? null : snapshot()]);
      }
      if (this.next === 'stop') { this.stopped = true; this.on = false; }
      else if (this.next.startsWith('fast:')) {
        const p = this.next.split('\t'), want = new Set(), lines = {};
        for (let i = 2; i + 1 < p.length; i += 2) lines[p[i]] = new Set(p[i + 1].split(',').map(Number));
        this.all.stops.forEach(function (s, i) { if (s && lines[s.file] && lines[s.file].has(s.line)) want.add(i); });
        this.want = want; this.raw = +p[1]; this.fast = true;
      }
      this.next = 'go';
    } finally { this.busy = false; }
  }
}

// What the calls written in a JavaScript program do
class JsDebug extends PageDebug {
  constructor(conf, all) { super(conf, all); this.root = { depth: 0, stop: -1 }; this.top = this.root; }

  hooks(w) {
    const T = this;
    w.$i = function (func) { if (!T.on || T.busy) return null; return { parent: T.top, depth: T.top.depth + 1, stop: -1, func: func, resumed: false, left: false }; };
    w.$o = function (f) { if (f && !T.busy) T.top = f.resumed ? T.root : f.parent; };
    w.$w = function (f, x) { if (f && !T.busy) T.top = f.resumed ? T.root : f.parent; return x; };
    w.$l = function (f, x) { if (f && !T.busy) { T.top = f.resumed ? T.root : f.parent; f.left = true; } return x; };
    w.$b = function (f, x) {
      if (f && !T.busy) {
        if (f.left) { f.left = false; if (T.top !== f) { f.parent = T.top; f.depth = T.top.depth + 1; f.resumed = false; } } else f.resumed = true;
        T.top = f;
      }
      return x;
    };
    w.$d = function (id, f) {
      if (T.stopped) throw { idleReported: true };
      if (!T.on || T.busy || !f) return false;
      if (f.left) { f.left = false; f.parent = T.top; f.depth = T.top.depth + 1; }
      const before = f.stop, S = T.all.stops;
      T.top = f; f.stop = id; T.here = id;
      if (T.fast && !T.want.has(id) && f.depth > T.raw) return false;
      return before < 0 || before >= id || S[before].line !== S[id].line;
    };
    w.$s = function (ev) { T.tell(ev); };
  }
  tell(ev) {
    const T = this;
    const all = this.all, here = this.here;
    this.talk(function () { return T.snapshot(ev); }, function (src) {
      try {
        let v;
        const al = all.stops[here].alias || {}, used = Object.keys(al).filter(function (n) { return new RegExp('(^|[^\\w$.])' + n.replace(/\$/g, '\\$') + '(?![\\w$])').test(src); });
        const given = used.length ? 'const ' + used.map(function (n) { return n + '=' + al[n]; }).join(',') + ';' : '';
        try { v = ev(given ? '(()=>{' + given + 'return (' + src + '\n)})()' : '(' + src + '\n)'); } catch (e) { if (!e || e.name !== 'SyntaxError') throw e; v = ev(given ? '{' + given + src + '\n}' : src); }
        return [jsShow(v), false];
      } catch (e) { return [e && e.name ? e.name + ': ' + e.message : jsShow(e), true]; }
    });
    if (this.stopped) throw { idleReported: true };
  }
  snapshot(ev) {
    const s = this.all.stops[this.here], T = this;
    const read = function (list) {
      const l = [];
      for (const n of list) {
        // a let or const that isn't there yet can't be read
        try { const al = s.alias && s.alias[n], v = ev(al || n); if (al && v === undefined) continue; l.push([n, v === undefined ? '' : jsType(v), jsShow(v)]); } catch (e) {}
        if (l.length >= 80) break;
      }
      return l;
    };
    const locals = [];
    if (s.self) {
      try {
        const me = ev('this');
        if (me && typeof me === 'object' && !(me.window === me)) {
          locals.push(['this', jsType(me), jsShow(me)]);
          for (const k of Object.keys(me).slice(0, 40)) {
            const g = Object.getOwnPropertyDescriptor(me, k);
            if (g && !g.get) locals.push(['this.' + k, jsType(g.value), jsShow(g.value)]);
          }
        }
      } catch (e) {}
    }
    const stack = [];
    for (let f = T.top; f.parent && stack.length < 100; f = f.parent) { const x = T.all.stops[f.stop]; if (x) stack.push([x.func, x.line, x.file]); }
    return { file: s.file, line: s.line, func: s.func, depth: T.top.depth, raw: T.top.depth, thread: 0, locals: locals.concat(read(s.locals)), globals: read(s.globals), stack: stack };
  }
}

function pageScript(url) {
  return new Promise(function (ok, no) {
    const s = document.createElement('script');
    s.src = url; s.onload = ok; s.onerror = function () { no(new Error("the TypeScript compiler couldn't be loaded")); };
    document.head.appendChild(s);
  });
}

// The names a .ts file imports and what they are in its JavaScript: {names: {media: 'voti_1.media'}, hidden: voti_1…}
function jsImports(ts, file, text, js) {
  const mods = {}, names = {}, hidden = new Set();
  let m;
  const re = /^(?:const|var|let) ([\w$]+_\d+) = (?:__import\w+\()?require\((["'])(.*?)\2\)/gm;
  while ((m = re.exec(js))) { hidden.add(m[1]); (mods[m[3]] = mods[m[3]] || []).push(m[1]); }
  for (const h of js.matchAll(/^var (__\w+) = \(this && this\.\1\)/gm)) hidden.add(h[1]);        // what tsc adds: __importStar…
  if (!hidden.size) return null;
  const src = ts.createSourceFile(file, text, ts.ScriptTarget.ES2023, false, /x$/.test(file) ? ts.ScriptKind.TSX : ts.ScriptKind.TS);
  for (const s of src.statements) {
    if (!ts.isImportDeclaration(s) || !s.importClause || s.importClause.isTypeOnly) continue;
    const c = s.importClause, l = mods[s.moduleSpecifier.text], v = l && (l.length > 1 ? l.shift() : l[0]);
    if (!v) continue;
    if (c.name) names[c.name.text] = v + '.default';
    if (c.namedBindings && c.namedBindings.elements) for (const e of c.namedBindings.elements) if (!e.isTypeOnly) names[e.name.text] = v + '[' + JSON.stringify((e.propertyName || e.name).text) + ']';
  }
  return { names: names, hidden: hidden };
}

// Debug on a .js or a .ts file. entry: its path in the open folder
async function debugJS(files, dir, o) {
  if (!window.idleTS) await pageScript((window.IDLE_TS_BASE || 'pyapp://localhost/ts/') + 'host.js');
  await window.idleTS.load(window.IDLE_TS_BASE ? window.IDLE_TS_BASE + 'typescript.tar.gz' : undefined);
  const entry = dir ? dir + '/' + o.file : o.file, map = JSON.parse(files), all = { stops: [], funcs: 0 };
  const dbg = new JsDebug(o.debug, all);
  const extra = {
    entry: entry, modules: {}, maps: {},
    prepare: function (p, text) {
      if (p.endsWith('.json')) return text;
      const im = window.idleTS.isTS(p) && map[p] !== undefined ? jsImports(window.ts, p, map[p], text) : null;
      return new JsInstrument(window.ts, p, text, extra.maps[p], all, im).run();
    },
    enter: function (w) { dbg.hooks(w); },
    // the code asked for by "stop": what still waits (timers, promises) doesn't start
    over: function () { return !!dbg.stopped; }
  };
  if (window.idleTS.isTS(entry)) {
    window.runTS(files, dir, entry, o.file, extra);
    return;
  }
  extra.modules[entry] = map[entry] || '';
  window.runJS(map[entry] || '', files, dir, o.file, extra);
}
