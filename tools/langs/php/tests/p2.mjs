// PHP in the debugger: node p2.mjs <lab>
const { run, show, line } = await import('../../test.mjs');
const D = async (n, f, main, bps, cmds, o = {}) => { console.log('== ' + n); const r = await run({ lang: 'php', file: main, args: [], debug: { bps, first: !Object.keys(bps).length } }, f, o.dir || '', o.in || [], cmds); r.pauses.forEach(p => console.log('  @ ' + line(p))); show(r); return r; };
const A = `<?php
const RATE = 2;
class Dog {
  private int $age = 3;
  public function __construct(public string $name) {}
  public function speak(int $n): string {
    $s = str_repeat("bau ", $n);
    return $s . $this->name;
  }
}
function add($a, $b) {
  $c = $a + $b;
  return $c;
}
$d = new Dog("Rex");
$l = [1, 2, 'k' => ['x' => 1.5]];
echo $d->speak(2), "\\n";
$r = add(3, 4);
for ($i = 0; $i < 3; $i++) {
  $r += $i;
}
$f = fn($x) => $x * 2;
echo $f(4), "\\n";
echo "end $r\\n";
`;
await D('steps', { 'a.php': A }, 'a.php', {}, ['over', 'over', 'into', 'over', 'out', 'into', 'over', 'over', 'back', 'back', 'over', 'over', 'over', 'over', 'over', 'over', 'over', 'over', 'over', 'over', 'over', 'over']);
await D('breakpoints, eval, watch', { 'a.php': A }, 'a.php', { 'a.php': [8, 20] }, ['watches:["$n * 10","$this->name","$zz"]', 'eval:$n = 9', 'eval:strtoupper($this->name)', 'eval:$this->age = 30', 'eval:nope()', 'eval:1 +', 'eval:echo "x\\n";', 'eval:throw new Exception("boh")', 'continue', 'eval:$r = 100', 'eval:$new = [1]', 'continue', 'continue', 'continue']);
await D('other files, dir', { 'p/a.php': `<?php\nrequire 'lib.php';\n$x = f(1);\necho $x, "\\n";`, 'p/lib.php': `<?php\nfunction f($n) {\n  $m = $n + 1;\n  return $m;\n}` }, 'a.php', { 'p/lib.php': [4] }, ['over', 'over', 'over'], { dir: 'p' });
await D('long loop', { 'a.php': `<?php\n$s = 0;\nfor ($i = 0; $i < 3000000; $i++) {\n  $s += $i;\n}\necho "$s\\n";\n$z = 1;\n` }, 'a.php', { 'a.php': [2, 7] }, ['continue', 'continue']);
await D('step over a long call', { 'a.php': `<?php\nfunction w() {\n  $s = 0;\n  for ($i = 0; $i < 1000000; $i++) {\n    $s += $i;\n  }\n  return $s;\n}\n$a = w();\necho "$a\\n";\n` }, 'a.php', {}, ['over', 'over', 'over']);
await D('generators, exceptions, callbacks', { 'a.php': `<?php\nfunction g() {\n  yield 1;\n  yield 2;\n}\nforeach (g() as $v) {\n  echo $v, "\\n";\n}\n$m = array_map(function ($x) {\n  return $x + 1;\n}, [1, 2]);\ntry {\n  throw new Exception("e");\n} catch (Exception $e) {\n  echo $e->getMessage(), "\\n";\n}\n$q = 1 / 0;\n` }, 'a.php', {}, Array(24).fill('into'));
await D('stop', { 'a.php': `<?php\n$a = 1;\necho "no\\n";` }, 'a.php', {}, ['stop']);
await D('input', { 'a.php': `<?php\n$n = readline("n? ");\necho $n, "\\n";` }, 'a.php', {}, ['over', 'over'], { in: ['5'] });
await D('values', { 'a.php': `<?php\nenum E { case A; }\nclass N { public $n; protected ?N $p = null; private static $st = 1; }\n$n = new N; $n->n = $n; $e = E::A; $c = function() {}; $dt = new DateTime('2020-01-02'); $ao = new ArrayObject([1]); $f = 1.0; $long = str_repeat('è"\\\\', 400); $bin = "\\xff\\x00a"; $ref = &$f; $big = range(1, 1000); $nul = null; $h = fopen('php://memory', 'r'); $an = new class { public $z = 1; };\n$x = 1;` }, 'a.php', { 'a.php': [5] }, []);
process.exit(0);
