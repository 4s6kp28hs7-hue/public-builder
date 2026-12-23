// The official tests of PHP (.phpt) in Idle Pro: node p3.mjs <lab> <php-src> <folder or file>… [--debug] [--show]
// The ones that need a missing extension, a server, other processes or fibers are left out.
import fs from 'fs'; import path from 'path';
const { run } = await import('../../test.mjs');
const src = process.argv[3], debug = process.argv.includes('--debug'), showAll = process.argv.includes('--show');
const list = [];
const walk = d => { if (d.endsWith('.phpt')) { list.push(d); return; } for (const e of fs.readdirSync(d, { withFileTypes: true })) { const p = d + '/' + e.name; if (e.isDirectory()) walk(p); else if (p.endsWith('.phpt')) list.push(p); } };
process.argv.slice(4).filter(a => !a.startsWith('--')).forEach(d => walk(src + '/' + d));
const parts = t => { const o = {}; let k = null; for (const l of t.split('\n')) { const m = /^--([_A-Z]+)--\r?$/.exec(l); if (m) { k = m[1]; o[k] = []; } else if (k) o[k].push(l); } for (const i in o) { if (i === 'FILE') o[i].push(''); o[i] = o[i].join('\n'); } return o; };
const esc = s => s.replace(/[.*+?^${}()|[\]\\\/]/g, '\\$&');
const format = e => { let o = '', re = /%r([\s\S]*?)%r/g, at = 0, m; const f = t => esc(t).replace(/%e/g, '\\/').replace(/%s/g, '[^\\r\\n]+').replace(/%S/g, '[^\\r\\n]*').replace(/%a/g, '[\\s\\S]+').replace(/%A/g, '[\\s\\S]*').replace(/%w/g, '\\s*').replace(/%i/g, '[+-]?\\d+').replace(/%d/g, '\\d+').replace(/%x/g, '[0-9a-fA-F]+').replace(/%f/g, '[+-]?(?:\\d+|(?=\\.\\d))(?:\\.\\d+)?(?:[Ee][+-]?\\d+)?').replace(/%c/g, '.').replace(/%0/g, '\\x00'); while ((m = re.exec(e))) { o += f(e.slice(at, m.index)) + '(?:' + m[1] + ')'; at = m.index + m[0].length; } return o + f(e.slice(at)); };
const has = new Set('core date ctype filter tokenizer calendar pdo pdo_sqlite sqlite3 iconv json pcre random hash spl standard reflection lexbor uri mbstring session'.split(' '));
let ok = 0, skip = 0; const bad = [];
for (const f of list) {
  const name = path.basename(f, '.phpt') + '.php', t = parts(fs.readFileSync(f, 'latin1')), code = t.FILE;
  if (code === undefined || t.POST || t.POST_RAW || t.GET || t.COOKIE || t.CGI || t.STDIN || t.PHPDBG || t.CAPTURE_STDIO || t.ENV || t.ARGS || t.XFAIL
    || (t.EXTENSIONS || '').split(/\s+/).some(e => e && !has.has(e)) || (t.SKIPIF || '').match(/PHP_INT_SIZE\s*(>|!=|==)\s*[48]|WIN|online|zend_test|SKIP_|function_exists|extension_loaded\(['"](?!mbstring|session)|class_exists|PHP_OS|root|posix|proc_open|opcache|locale|setlocale/i)
    || /Fiber|proc_open|\b(exec|shell_exec|passthru|popen|system)\(|stream_socket|fsockopen|pcntl|php_cgi|opcache_|zend_test|posix_|link\(|chmod|https?:\/\/(?!www\.w3|example)|dl\(|setlocale|memory_get_peak|umask|zend\.assertions|set_time_limit|server\.inc|run-tests/i.test(code)) { skip++; continue; }
  const files = { ['t/' + name]: Buffer.from(code, 'latin1').toString('utf8') };
  if (Buffer.from(files['t/' + name]).toString('latin1') !== code) { skip++; continue; }
  for (const m of code.matchAll(/['"\/]([\w.\/-]+\.(?:inc|php|txt|json|ini))['"]/g)) { const p = path.join(path.dirname(f), m[1]); if (fs.existsSync(p) && fs.statSync(p).isFile()) files['t/' + m[1].replace(/^\/+/, '')] = fs.readFileSync(p, 'utf8'); }
  process.env.X = '';
  globalThis.PHPT_INI = 'display_errors=1\nerror_prepend_string=\nprecision=14\nserialize_precision=-1\ndate.timezone=UTC\nmemory_limit=128M\nfatal_error_backtraces=Off\nzend.exception_ignore_args=0\nzend.exception_string_param_max_len=15\nshort_open_tag=0\nzend.assertions=1\nsession.auto_start=0\n' + (t.INI || '').replace(/\{PWD\}/g, '/t');
  const r = await run({ lang: 'php', file: name, args: [], ini: globalThis.PHPT_INI, debug: debug ? { bps: { 'x.php': [1] }, first: false } : null }, files, 't');
  let out = r.out.filter(x => x[0] === 'out' || x[0] === 'ask').map(x => x[1]).join('\n').replace(/\r\n/g, '\n').replace(/\r$/gm, '').trim();
  const err = r.out.filter(x => x[0] === 'err').map(x => x[1]).join('\n');
  const want = ((t.EXPECT ?? t.EXPECTF ?? t.EXPECTREGEX ?? '').replace(/\r\n/g, '\n')).trim();
  const w8 = Buffer.from(want, 'latin1').toString('utf8');
  let good = false;
  try { good = t.EXPECT !== undefined ? out === w8 : new RegExp('^' + (t.EXPECTF !== undefined ? format(w8) : w8) + '$', 'su').test(out); } catch (e) { try { good = new RegExp('^' + (t.EXPECTF !== undefined ? format(w8) : w8) + '$', 's').test(out); } catch (e) { } }
  if (good) ok++; else { bad.push(f.slice(src.length + 1)); if (showAll) console.log('---- ' + f + '\n' + out.slice(0, 1500) + '\n· err: ' + err.slice(0, 500) + '\n· want:\n' + w8.slice(0, 1500)); }
}
console.log(`${ok} ok, ${bad.length} different, ${skip} left out`); fs.writeFileSync('bad.txt', bad.join('\n'));
process.exit(0);
