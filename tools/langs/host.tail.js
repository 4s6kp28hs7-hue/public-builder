
// --- Ruby: the module of the ruby.wasm project is a library, started by hand (its JavaScript bridge isn't used)
function rubyParts() {
  let ex = null;
  const enc = new TextEncoder();
  const text = function (s) {
    const b = enc.encode(s);
    const p = ex.cabi_realloc(0, 0, 1, b.length || 1);
    new Uint8Array(ex.memory.buffer).set(b, p);
    return [p, b.length];
  };
  return {
    imports: function (im) {
      const none = function (m) { return new Proxy({}, { get: function (t, k) {
        if (k === 'rb_wasm_throw_prohibit_rewind_exception') return function () { throw new Error('Ruby: this call is not available here'); };
        return function () { return 0; };
      }, has: function () { return true; } }); };
      im['rb-js-abi-host'] = none();
      im['canonical_abi'] = none();
    },
    start: function (inst, args, code) {
      ex = inst.exports;
      if (ex._initialize) ex._initialize();
      const base = ex.cabi_realloc(0, 0, 4, args.length * 8);
      args.forEach(function (a, i) {
        const t = text(a);
        new DataView(ex.memory.buffer).setUint32(base + i * 8, t[0], true);
        new DataView(ex.memory.buffer).setUint32(base + i * 8 + 4, t[1], true);
      });
      ex['ruby-init: func(args: list<string>) -> ()'](base, args.length);
      const c = text(code);
      const f = ex['rb-eval-string-protect: func(str: string) -> tuple<handle<rb-abi-value>, s32>'];
      return f(c[0], c[1]);
    }
  };
}

// --- PHP: php.wasm (tools/langs/php) is the official PHP with idle.c, which is also the debugger. "/" is the open folder, and the
// program starts in the folder of its file, so require __DIR__ . '/../x.php' works too
function runPHP(files, dir, o, base) {
  const all = JSON.parse(files), full = o.file ? (dir ? dir + '/' + o.file : o.file) : '';
  if (full && all[full] === undefined) throw new Error('file not found: ' + full);
  if (full && !/<\?(php|=)/i.test(all[full])) post('info', 'There is no <?php in this file, so PHP prints it as it is: the code goes after <?php');
  const place = /(^|\s|\()\/((?:[^\s:()]|\\ )+\.\w+)(?=[:(]| on line |$)/g;
  // o.check: php -l, o.code: php -r
  const args = o.repl ? [] : [o.code || '/' + full].concat(o.args || []);
  window.runWasm('', files, dir, 'php', [], {
    url: base + 'php.wasm.gz', kit: {}, tmp: true, top: true, root: '', debug: o.debug, argv: ['php'].concat(args),
    env: { IDLE_JOB: o.code ? 'line' : o.check ? 'lint' : '', IDLE_DEBUG: o.debug ? '1' : '', IDLE_DIR: '/' + dir, IDLE_ZONE: Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC', HOME: '/', USER: 'idle', TMPDIR: '/tmp', IDLE_INI: o.ini || '' },
    // the files as they're called in the app: without the first /
    onErr: function (l) {
      const n = /^#(\d+) /.exec(l);                 // too much recursion: not the whole stack
      if (n && +n[1] >= 20) return +n[1] === 20 ? '  …' : null;
      return l.replace(place, function (m, a, f) { return all[f] === undefined ? m : a + f; });
    }
  });
}

const kits = new Map();
async function kitText(f) {
  if (!kits.has(f)) kits.set(f, new TextDecoder().decode(await bytesOf((window.IDLE_LANG_BASE || 'pyapp://localhost/lang/') + f)));
  return kits.get(f);
}

// Runs a file of a language. o: {lang, file (its name in its folder), args, debug: {bps, first} or null, repl}
window.runLang = async function (files, dir, o) {
  const base = window.IDLE_LANG_BASE || 'pyapp://localhost/lang/';
  try {
    if (o.lang === 'javascript') {
      await debugJS(files, dir, o);
    } else if (o.lang === 'lua') {
      const kit = { 'boot.lua': await kitText('boot.lua') };
      window.runWasm('', files, dir, 'lua', o.args, {
        url: base + 'lua.wasm', kit: kit, debug: o.debug, env: { IDLE_DEBUG: o.debug ? '1' : '' },
        argv: o.repl ? ['lua', '-i'] : ['lua', '/.idle/boot.lua', o.file] });
    } else if (o.lang === 'ruby') {
      const kit = { 'boot.rb': await kitText('boot.rb') };
      const r = rubyParts();
      window.runWasm('', files, dir, 'ruby', o.args, {
        url: base + 'ruby/ruby.wasm', kit: kit, debug: o.debug,
        env: { IDLE_DEBUG: o.debug ? '1' : '', IDLE_FILE: o.repl ? '' : o.file, IDLE_ARGS: JSON.stringify(o.args || []), HOME: '/' },
        imports: r.imports,
        start: function (inst) { r.start(inst, ['ruby', '-EUTF-8', '-e_=0'], "eval(File.read('/.idle/boot.rb'), TOPLEVEL_BINDING.dup, '/.idle/boot.rb')"); } });
    } else if (o.lang === 'java') {
      await runJava(files, dir, o, base);
    } else if (o.lang === 'go') {
      await runGo(files, dir, o, base);
    } else if (o.lang === 'php') {
      runPHP(files, dir, o, base);
    } else if (o.lang === 'perl') {
      await runPerl(files, dir, o, base);
    } else if (o.lang === 'r') {
      await runR(files, dir, o, base);
    } else if (o.lang === 'zig') {
      await runZig(files, dir, o, base);
    } else if (o.lang === 'csharp') {
      await runCSharp(files, dir, o, base);
    } else throw new Error('unknown language ' + o.lang);
  } catch (e) {
    post('err', 'Runtime error: ' + String((e && e.message) || e));
    post('done', '');
  }
};
})();
