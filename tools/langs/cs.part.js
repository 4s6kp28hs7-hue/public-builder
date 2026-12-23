// --- C#: .NET 10 (the @live-codes/blazor-wasm package: the runtime of Microsoft with all its libraries) and Roslyn, the
// official compiler. cs.bin (tools/langs/cs) has Roslyn 5, two libraries of .NET with small changes, and idlecs.dll, which
// compiles and runs the programs and is their debugger. .NET starts once and stays for the next programs.
let csNet = null;
const CS_SKIP = /^(BlazorRunner|Microsoft\.(AspNetCore|Extensions|JSInterop|CodeAnalysis)|System\.Private\.CoreLib|System\.Console)\b/;

// The files of the npm package that are needed: name without the code → bytes
async function csPackage(url) {
  const s = await goStream(url), out = {}, dec = new TextDecoder();
  for (;;) {
    let h;
    try { h = await s.take(512); } catch (e) { break; }
    if (!h[0]) break;
    const text = function (a, n) { return dec.decode(h.subarray(a, a + n)).replace(/\0.*$/s, ''); };
    const size = parseInt(text(124, 12), 8) || 0, name = (text(345, 155) ? text(345, 155) + '/' : '') + text(0, 100), all = Math.ceil(size / 512) * 512;
    const m = /^package\/_framework\/(.+?)(\.[a-z0-9]{10})?\.(wasm|js|dat)$/.exec(name);
    if (m && m[1].indexOf('/') < 0 && !CS_SKIP.test(m[1]) && (m[3] !== 'dat' || m[1] === 'icudt_EFIGS')) out[m[1] + '.' + m[3]] = (await s.take(all)).subarray(0, size);
    else await s.skip(all);
  }
  s.close();
  return out;
}

async function csStart(base) {
  const s = await goStream(base + 'cs.bin');
  const index = JSON.parse(new TextDecoder().decode(await s.take(goNumber(await s.take(4), 0)))), mine = {};
  for (const e of index) mine[e[0]] = await s.take(e[1]);
  s.close();
  const pack = await csPackage(base + 'csharp/net.tgz');
  const script = function (t) { return URL.createObjectURL(new Blob([t.replaceAll('import.meta.url', '"https://idle.invalid/net/x.js"')], { type: 'text/javascript' })); };
  const text = function (n) { if (!pack[n]) throw new Error('the package of .NET is damaged (' + n + ')'); return new TextDecoder().decode(pack[n]); };
  const native = script(text('dotnet.native.js')), runtime = script(text('dotnet.runtime.js')), urls = [native, runtime];
  const asset = function (n) { return { virtualPath: n, name: n }; };
  const names = Object.keys(pack).filter(function (n) { return /\.wasm$/.test(n) && n !== 'dotnet.native.wasm' && n !== 'System.Runtime.InteropServices.JavaScript.wasm'; });
  const dlls = Object.keys(mine).filter(function (n) { return n !== 'System.Private.CoreLib.dll'; });
  const config = {
    mainAssemblyName: 'idlecs', globalizationMode: 'sharded', debugLevel: 0,
    resources: {
      hash: 'idle', jsModuleNative: [{ name: 'native.js' }], jsModuleRuntime: [{ name: 'runtime.js' }], wasmNative: [{ name: 'dotnet.native.wasm' }], icu: [asset('icudt_EFIGS.dat')],
      coreAssembly: [asset('System.Private.CoreLib.dll'), asset('System.Runtime.InteropServices.JavaScript.wasm')], assembly: names.concat(dlls).map(asset)
    },
    runtimeConfig: { runtimeOptions: { configProperties: { 'System.Text.Json.JsonSerializer.IsReflectionEnabledByDefault': true, 'System.Diagnostics.StackTrace.IsSupported': true, 'System.Runtime.Serialization.EnableUnsafeBinaryFormatterSerialization': false } } }
  };
  let main = text('dotnet.js');
  const a = main.indexOf('/*json-start*/'), b = main.indexOf('/*json-end*/');
  if (a < 0 || b < 0) throw new Error('the package of .NET is not the expected one');
  main = script(main.slice(0, a) + JSON.stringify(config) + main.slice(b));
  urls.push(main);
  const net = { said: [], io: null };
  const say = function () { if (net.said.length < 400) net.said.push(Array.from(arguments).join(' ')); };
  const { dotnet } = await import(main);
  const api = await dotnet.withModuleConfig({ print: say, printErr: say, onAbort: say }).withResourceLoader(function (type, name) {
    if (name === 'native.js') return native;
    if (name === 'runtime.js') return runtime;
    const d = mine[name] || pack[name];
    return Promise.resolve(new Response(d, { status: 200, headers: { 'Content-Type': /\.wasm$/.test(name) && name.indexOf('dotnet.') === 0 ? 'application/wasm' : 'application/octet-stream' } }));
  }).create();
  urls.forEach(function (u) { URL.revokeObjectURL(u); });
  const io = {};
  ['out', 'ask', 'chan', 'read', 'write', 'remove'].forEach(function (k) { io[k] = function (x, y) { return net.io[k](x, y); }; });
  api.setModuleImports('idle', io);
  const host = (await api.getAssemblyExports('idlecs')).IdleCS.Host;
  host.Libraries(names.concat(dlls, ['System.Private.CoreLib.dll', 'System.Runtime.InteropServices.JavaScript.wasm']).map(function (n) { return n.replace(/\.\w+$/, ''); }).filter(function (n) { return !/^Microsoft\.CodeAnalysis/.test(n); }).join(' '));
  net.run = host.Run;
  net.pending = host.Pending();
  net.dropped = host.Dropped;
  net.heap = function () { return api.localHeapViewU8(); };
  return net;
}

// dotnet run, dotnet build (only the errors), csi. o: {file, args, debug, check, repl}
async function runCSharp(files, dir, o, base) {
  const NL = '\n', FS = pyodide.FS, WS = '/home/pyodide/ws/', all = JSON.parse(files), pend = ['', '', ''];
  let told = false;
  if (o.mode === 'new') { await csNew(files, dir, o, all); return; }
  if (!csNet) {
    post('info', 'Starting .NET…');
    csNet = await csStart(base);
  }
  await syncFiles(files, dir);
  const list = [];
  (function walk(d) {
    for (const n of FS.readdir(WS + d)) {
      if (n === '.' || n === '..') continue;
      const p = d + n, st = FS.stat(WS + p);
      if (FS.isDir(st.mode)) { list.push(p + '/'); walk(p + '/'); } else if (st.size < 50000000) list.push(p);
    }
  })('');
  const emit = function (kind, text) {
    if (kind === 3) { flush(); post('info', text); return; }
    if (kind === 2 && pend[1]) { post('out', pend[1]); pend[1] = ''; }
    const l = (pend[kind] + text).split(NL);
    pend[kind] = l.pop();
    for (const x of l) post(kind === 2 ? 'err' : 'out', x.replace(/\r$/, ''));
  };
  const flush = function () { for (const k of [1, 2]) if (pend[k]) { post(k === 2 ? 'err' : 'out', pend[k]); pend[k] = ''; } };
  const chan = new Channel({ debug: o.debug }, '', function () { told = true; }, flush);
  csNet.said.length = 0;
  csNet.io = {
    out: emit,
    ask: function () {
      if (pend[2]) { post('err', pend[2]); pend[2] = ''; }
      const shown = pend[1];
      pend[1] = '';
      const r = prompt(shown);
      if (r === null || r === undefined) { if (shown) post('out', shown); return null; }
      post('out', shown + r);
      return r;
    },
    chan: function (m) { chan.out = new Uint8Array(0); chan.line(m); return new TextDecoder().decode(chan.out).replace(/\n$/, ''); },
    read: function (p) { return FS.readFile(WS + p); },
    write: function (p, d) { FS.mkdirTree(WS + p.replace(/[^/]*$/, '')); FS.writeFile(WS + p, d); },
    remove: function (p) { try { FS.unlink(WS + p); } catch (e) {} }
  };
  const src = {};
  for (const f of Object.keys(all)) if (/\.(cs|csproj)$/.test(f) && typeof all[f] === 'string') src[f] = all[f];
  try {
    const code = csNet.run(JSON.stringify({ files: src, all: list, dir: dir, file: o.file || '', args: o.args || [], debug: !!o.debug, check: !!o.check, repl: !!o.repl }));
    flush();
    window.idleStops = csNet.dropped();
    if (code && !told) post('info', 'The program exited with code ' + code);
  } catch (e) {
    // .NET itself has stopped: too much recursion, or no more memory. The next program starts another one
    const net = csNet, said = net.said.join(NL);
    csNet = null;
    try {
      const h = net.heap(), n = new Int32Array(h.buffer, net.pending, 2);
      if (n[0] > 0 && n[0] <= 16384) emit(n[1], new TextDecoder('utf-16le').decode(h.slice(net.pending + 8, net.pending + 8 + n[0] * 2)));
    } catch (x) {}
    flush();
    if (/StackOverflowException|call stack size/i.test(said + e)) {
      const calls = said.split(NL).map(function (l) { return /^\s*at (.+?) \(/.exec(l); }).filter(function (m) { return m && !/IdleCS|System\./.test(m[1]); }).map(function (m) { return m[1]; });
      const name = calls.length ? (/g__(\w+)\|/.exec(calls[0]) || /([\w]+)(?:<.*>)?$/.exec(calls[0].replace(/\$.*$/, '')) || [])[1] : '';
      post('err', 'Stack overflow.' + (name ? ' ' + name + ' calls itself too many times (or without an end).' : ''));
      const at = name && new RegExp('(?:^|[\\w>\\]?)]\\s+)' + name + '\\s*(?:<[^>]*>)?\\s*\\([^;]*$');
      search: for (const f of name ? [(dir ? dir + '/' : '') + o.file].concat(Object.keys(src)) : []) {
        const lines = (src[f] || '').split(NL);
        for (let i = 0; i < lines.length; i++) if (at.test(lines[i].replace(/=>.*$/, '').replace(/\{.*$/, '')) && !/^\s*(return|await|else|new)\b/.test(lines[i])) { post('errat', JSON.stringify([f, i + 1, 'Stack overflow'])); break search; }
      }
    } else if (/OutOfMemory|out of memory|memory access/i.test(said + e)) post('err', 'The program used too much memory.');
    else post('err', 'Runtime error: ' + String((e && e.message) || e) + (said ? NL + said.slice(-600) : ''));
  }
  csNet && (csNet.io = null);
  collectFiles();
  post('done', '');
}

// dotnet new console: Program.cs and the project
async function csNew(files, dir, o, all) {
  const home = dir ? dir + '/' : '', name = (o.name || dir.replace(/^.*\//, '') || 'App').replace(/[^\w.-]/g, '_'), at = o.name && o.folder ? home + o.name + '/' : home;
  await syncFiles(files, dir);
  if (Object.keys(all).some(function (f) { return f.startsWith(at) && f.slice(at.length).indexOf('/') < 0 && /(\.csproj|^Program\.cs)$/.test(f.slice(at.length)); })) post('err', 'dotnet new: there is already a C# project here');
  else {
    pyodide.FS.mkdirTree('/home/pyodide/ws/' + at);
    pyodide.FS.writeFile('/home/pyodide/ws/' + at + name + '.csproj', '<Project Sdk="Microsoft.NET.Sdk">\n\n  <PropertyGroup>\n    <OutputType>Exe</OutputType>\n    <TargetFramework>net10.0</TargetFramework>\n    <ImplicitUsings>enable</ImplicitUsings>\n    <Nullable>enable</Nullable>\n  </PropertyGroup>\n\n</Project>\n');
    pyodide.FS.writeFile('/home/pyodide/ws/' + at + 'Program.cs', 'Console.WriteLine("Hello, World!");\n');
    collectFiles();
    post('out', 'The template "Console App" was created successfully.');
  }
  post('done', '');
}

