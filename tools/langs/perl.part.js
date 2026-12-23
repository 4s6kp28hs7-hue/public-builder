// --- Perl: perl.bin (tools/langs/perl) is the official perl and its library. "/" is the open folder and the program starts in
// the folder of its file. boot.pl is the debugger and the interactive mode.
let perlKit = null;
async function perlStart(base) {
  if (!perlKit) {
    const s = await goStream(base + 'perl.bin');
    const index = JSON.parse(new TextDecoder().decode(await s.take(goNumber(await s.take(4), 0)))), FS = pyodide.FS;
    for (const e of index) {
      const b = await s.take(e[1]);
      if (e[0] === 'perl.wasm') { perlKit = await WebAssembly.compile(b); continue; }
      const p = '/idle-perl/' + e[0];
      FS.mkdirTree(p.replace(/\/[^/]*$/, ''));
      FS.writeFile(p, b, { canOwn: true });
    }
    s.close();
  }
  try { pyodide.FS.mkdir('/idle-dev'); } catch (e) {}
  pyodide.FS.writeFile('/idle-dev/null', '');
  return perlKit;
}
// The hour of this iPad: "offset;when:offset…" from 1970 to 2040, and the names of the two hours
function zones() {
  const off = function (t) { return -new Date(t * 1000).getTimezoneOffset() * 60; }, l = [String(off(0))], end = 2208988800;
  for (let t = 0, now = off(0); t < end;) {
    const n = t + 30 * 86400;
    if (off(n) !== now) { let a = t, b = n; while (b - a > 60) { const m = Math.floor((a + b) / 2); if (off(m) === now) a = m; else b = m; } const at = Math.ceil(a / 60) * 60; now = off(n); l.push((off(at) === now ? at : at + 60) + ':' + now); }
    t = n;
  }
  const y = new Date().getFullYear(), name = function (d) {
    const s = { 60: 'CET', 120: 'CEST' }, o = -d.getTimezoneOffset(), z = Intl.DateTimeFormat('en-US', { timeZoneName: 'short' }).formatToParts(d).find(function (x) { return x.type === 'timeZoneName'; });
    const t = (z && z.value) || 'UTC';
    if (/^[A-Z]{2,5}$/.test(t)) return t;
    if (/^Europe\//.test(Intl.DateTimeFormat().resolvedOptions().timeZone || '') && s[o]) return s[o];
    return t.replace(':', '');
  };
  const a = new Date(y, 0, 1), b = new Date(y, 6, 1), std = a.getTimezoneOffset() >= b.getTimezoneOffset() ? a : b, sum = std === a ? b : a;
  return [l.join(';'), name(std) + ',' + name(sum)];
}
async function runPerl(files, dir, o, base) {
  const module = await perlStart(base), all = JSON.parse(files), full = o.file ? (dir ? dir + '/' + o.file : o.file) : '';
  const real = function (f) {
    const l = [];
    for (const x of (f.startsWith('/') ? f : dir + '/' + f).split('/')) { if (x === '..') l.pop(); else if (x && x !== '.') l.push(x); }
    return l.join('/');
  };
  const z = zones(), said = [];
  const argv = ['perl', '-I/perl'];
  if (o.debug) argv.push('-d');
  if (o.check) argv.push('-c');
  for (const f of o.flags || []) argv.push(f);
  if (o.code) argv.push('-e', o.code); else argv.push(o.repl ? '/.idle/boot.pl' : o.file);
  window.runWasm('', files, dir, 'perl', o.args || [], {
    module: module, top: true, root: '', tmp: true, kit: { 'boot.pl': await kitText('boot.pl') }, extra: { '/perl': '/idle-perl', '/dev': '/idle-dev' }, debug: o.debug, argv: argv,
    env: { IDLE_DIR: '/' + dir, IDLE_TZ: z[0], IDLE_TZN: z[1], PERL5DB: "BEGIN { require '/.idle/boot.pl' }", HOME: '/', USER: 'idle', TMPDIR: '/tmp', PATH: '/bin', PERL_HASH_SEED: '' },
    onErr: function (l) { if (said.length < 4000) said.push(l); l = l.replace(/ \(@INC entries checked: [^)]*\)/, ''); return l.replace(/ at \/\.idle\/boot\.pl line \d+\.$/, ''); },
    end: function (code, tell) {
      if (!code || o.repl) return;
      // the message of perl: "… at file line N." The first one for errors of the compiler, the last for a die
      const re = /^(.*?) at (\S.*?) line (\d+)(?:[.,]|$)/, hits = [];
      said.forEach(function (l) { const m = re.exec(l); if (m && all[real(m[2])] !== undefined && !/^\s/.test(l)) hits.push(m); });
      const text = said.join('\n'), first = /compilation errors|had too many errors|^Can't locate .* in @INC/m.test(text), h = first ? hits[0] : hits[hits.length - 1];
      if (h) { tell(); post('errat', JSON.stringify([real(h[2]), +h[3], h[1].replace(/ \(you may need to install.*$/, '')])); }
      const lost = /^Can't locate (\S+\.pm) in @INC/m.exec(text);
      if (lost) {
        const at = Object.keys(all).find(function (f) { return f === lost[1] || f.endsWith('/' + lost[1]); });
        if (at) { let d = at.slice(0, -lost[1].length).replace(/\/$/, ''); const from = dir ? dir.split('/') : [], to = d ? d.split('/') : []; while (from.length && from[0] === to[0]) { from.shift(); to.shift(); } d = from.map(function () { return '..'; }).concat(to).join('/') || '.';
          post('info', lost[1] + ' is in the folder: perl finds it with   use lib \'' + d + '\';   before the use'); }
        else post('info', 'Modules of CPAN can\'t be installed here: only the ones that come with perl, and the ones in the folder (use lib).');
      }
    }
  });
}
