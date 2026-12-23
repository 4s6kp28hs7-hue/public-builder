// PHP programs: node p1.mjs <lab> (see ../../test.mjs)
const { run, show } = await import('../../test.mjs');
const T = async (n, f, main, o = {}, dir = '', a = []) => { console.log('== ' + n); const r = await run({ lang: 'php', file: main, args: o.args || [], repl: o.repl }, f, dir, a); show(r); return r; };
await T('basics', { 'a.php': `<?php
declare(strict_types=1);
enum Suit: string { case Hearts = 'H'; case Spades = 'S'; public function label(): string { return ucfirst(strtolower($this->name)); } }
interface Shape { public function area(): float; }
abstract class Base implements Shape { public function __construct(protected readonly string $name) {} public function __toString(): string { return sprintf('%s: %.2f', $this->name, $this->area()); } }
final class Circle extends Base { public function __construct(private float $r) { parent::__construct('Circle'); } public function area(): float { return M_PI * $this->r ** 2; } }
class Temp { public float $c = 0 { set(float $v) { $this->c = max(-273.15, $v); } } public float $f { get => $this->c * 9 / 5 + 32; } }
function gen(int $n): Generator { for ($i = 0; $i < $n; $i++) { $x = yield $i => $i * $i; if ($x) echo "got $x\\n"; } return 'end'; }
echo new Circle(2), PHP_EOL, Suit::from('H')->label(), "\\n";
$t = new Temp; $t->c = -500; echo $t->f, "\\n";
foreach (gen(4) as $k => $v) echo "$k=$v "; echo "\\n";
$g = gen(3); $g->current(); $g->send('hello');
echo implode(',', array_map(fn($x) => $x * 2, array_filter(range(1, 10), fn($x) => $x % 2 === 0))), "\\n";
echo match(true) { 5 > 3 => 'yes', default => 'no' }, "\\n";
['a' => $a, 'b' => $b] = ['a' => 1, 'b' => 2]; echo $a + $b, "\\n";
echo "ciao mondo" |> strtoupper(...) |> strrev(...), "\\n";
echo json_encode(['à' => [1, 2.5, null], 'x' => true], JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE), "\\n";
var_dump(preg_match('/(\\w+)@(\\w+)\\.it/u', 'io@casa.it', $m), $m, 0.1 + 0.2);
echo date('Y') >= 2026 ? 'date ok' : 'date?', ' ', date_default_timezone_get(), "\\n";
$d = new DateTimeImmutable('2024-02-28'); echo $d->modify('+2 days')->format('D d/m/Y'), "\\n";
echo md5('a'), ' ', hash('sha256', 'a'), ' ', crc32('a'), "\\n";
echo mb_strlen('perché'), strlen('perché'), ' ', mb_substr('perché', -1), ' ', mb_convert_case('élan vital è', MB_CASE_TITLE), ' ', mb_str_pad('è', 5, '-', STR_PAD_BOTH), ' ', mb_strpos('città', 'à'), "\\n";
printf("%05.1f|%-6s|%06d|%x|%b\\n", 3.14159, 'ab', 42, 255, 5);
usort($list, fn($a, $b) => $a <=> $b);
` }, 'a.php');
await T('files, include, sqlite', { 'p/public/i.php': `<?php require __DIR__ . '/../src/lib.php'; require_once 'x.inc.php'; echo hi('Ada'), ' ', getcwd(), ' ', basename(__FILE__), "\\n";
file_put_contents('out.txt', "uno\\ndue\\n"); file_put_contents('out.txt', "tre\\n", FILE_APPEND | LOCK_EX); print_r(file('out.txt', FILE_IGNORE_NEW_LINES)); mkdir('d'); touch('d/z'); print_r(scandir('.')); unlink('d/z'); rmdir('d');
$h = fopen('c.csv', 'w'); fputcsv($h, ['a b', 'c"d', 3], escape: ''); fclose($h); echo file_get_contents('c.csv');
$db = new PDO('sqlite:t.db'); $db->exec('create table t(id integer primary key, n text)'); $s = $db->prepare('insert into t(n) values(?)'); foreach (['a','b'] as $n) $s->execute([$n]);
foreach ($db->query('select * from t', PDO::FETCH_ASSOC) as $r) echo json_encode($r), "\\n"; $m = new SQLite3(':memory:'); echo $m->querySingle('select sqlite_version()'), "\\n";
$t = tempnam(sys_get_temp_dir(), 'x'); file_put_contents($t, 'q'); echo filesize($t), "\\n"; print_r($argv); print_r(glob('*.txt')); echo PHP_SAPI, PHP_OS, "\\n"; spl_autoload_register(function ($c) { require __DIR__ . "/../src/$c.php"; }); echo Foo::X, "\\n"; fwrite(STDERR, "to stderr\\n"); exit(3);`,
  'p/src/lib.php': '<?php function hi($n) { return "Hi $n"; }', 'p/public/x.inc.php': '<?php ', 'p/src/Foo.php': '<?php class Foo { const X = 5; }' }, 'i.php', { args: ['uno', 'due tre'] }, 'p/public');
await T('input', { 'a.php': `<?php $n = readline("Nome? "); echo "Ciao $n\\n"; echo "Età? "; $e = (int)trim(fgets(STDIN)); echo $e + 1, "\\n"; fscanf(STDIN, "%d %d", $a, $b); echo $a * $b, "\\n"; while (($l = fgets(STDIN)) !== false) echo "[", rtrim($l), "]"; echo "\\n"; var_dump(readline());` }, 'a.php', {}, '', ['Ada', '20', '6 7', 'x', 'y']);
await T('warnings', { 'd/a.php': `<?php\necho $nope;\n$a = [1]; echo $a[5];\necho "ok\\n";\nfunction f(int $x) { return $x; }\nf("abc");` }, 'a.php', {}, 'd');
await T('parse error', { 'a.php': `<?php\n$x = 1\necho $x;` }, 'a.php');
await T('error in an included file', { 'a.php': `<?php require 'b.php'; g();`, 'b.php': `<?php\nfunction g() {\n  throw new RuntimeException("rotto");\n}` }, 'a.php');
await T('caught, finally', { 'a.php': `<?php try { try { nope(); } finally { echo "fin\\n"; } } catch (Error $e) { echo get_class($e), $e->getLine(), $e->getMessage(), "\\n"; } set_exception_handler(fn($e) => print("H:" . $e->getMessage() . "\\n")); throw new Exception("z");` }, 'a.php');
await T('recursion without end', { 'a.php': `<?php\nfunction r($n) { return r($n + 1) + 1; }\nr(0);` }, 'a.php');
await T('deep recursion', { 'a.php': `<?php\nfunction r($n) { return $n ? r($n - 1) + 1 : 0; }\necho r(300000), "\\n"; function s($n) { return $n ? array_sum(array_map(fn($x) => s($x), [$n - 1])) + 1 : 0; } echo s(3000), "\\n"; $x = []; for ($i = 0; $i < 20000; $i++) $x = [$x]; echo strlen(serialize($x)), "\\n"; unset($x); echo "ok\\n";` }, 'a.php');
await T('speed', { 'a.php': `<?php function fib($n) { return $n < 2 ? $n : fib($n - 1) + fib($n - 2); } $t = microtime(true); echo fib(30), "\\n"; echo round(microtime(true) - $t, 2), "s\\n"; $s = 0; for ($i = 0; $i < 10000000; $i++) $s += $i; echo $s, ' ', round(microtime(true) - $t, 2), "s\\n"; $a = range(1, 300000); shuffle($a); sort($a); echo $a[5], ' ', round(memory_get_peak_usage() / 1e6), "MB\\n"; for ($i = 0; $i < 20000; $i++) echo $i % 5000 ? '' : "$i\\n";` }, 'a.php');
await T('no tag', { 'a.php': `echo 1;` }, 'a.php');
await T('html', { 'a.php': `<ul>\n<?php foreach ([1,2] as $i): ?>\n  <li><?= $i ?></li>\n<?php endforeach; ?>\n</ul>` }, 'a.php');
await T('no fibers, network, processes', { 'a.php': `<?php try { $f = new Fiber(fn() => 1); $f->start(); } catch (Error $e) { echo $e->getMessage(), "\\n"; } echo @file_get_contents('http://x.it') === false ? "no net\\n" : ''; var_dump(shell_exec('ls')); session_start(); $_SESSION['a'] = 1; echo session_id() ? "session\\n" : ''; usleep(1000); echo gettype(iconv('UTF-8', 'ISO-8859-1', 'è')), strlen(mb_convert_encoding('è', 'UTF-16')), "\\n"; assert(false);` }, 'a.php');
await T('interactive', {}, '', { repl: true }, '', ['$a = 5', '$a * 2;', 'function f($x) {', '  return $x + 1;', '}', 'f(41)', 'echo "hi\\n";', '[1,"a"=>2]', 'nope()', 'foreach ([1,2] as $i) {', 'echo $i; }', 'new DateTime("2020-01-01")', '1 +', '2', 'exit']);
process.exit(0);
