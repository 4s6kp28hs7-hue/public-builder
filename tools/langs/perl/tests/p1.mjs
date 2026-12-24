// Perl: programs and debugger. node p1.mjs <lab> [name] (see ../../test.mjs)
const { run, show, line } = await import('../../test.mjs');
const only = process.argv[3];
const R = async (n, f, main, o = {}) => { if (only && !n.includes(only)) return; console.log('== ' + n); const r = await run({ lang: 'perl', file: main, args: o.args || [], ...o.more }, f, o.dir || '', o.in || []); show(r); return r; };
const D = async (n, f, main, bps, cmds, o = {}) => { if (only && !n.includes(only)) return; console.log('== ' + n); const r = await run({ lang: 'perl', file: main, args: [], debug: { bps, first: !Object.keys(bps).length } }, f, o.dir || '', o.in || [], cmds); r.pauses.forEach(p => console.log('  @ ' + line(p))); show(r); return r; };
await R('basics', { 'p/a.pl': `use strict; use warnings;
use POSIX qw(floor strftime); use List::Util qw(sum max first); use Data::Dumper; use JSON::PP;
my %h = (b => 1, a => 2); print join(',', map { "$_=$h{$_}" } sort keys %h), "\\n";
print "args @ARGV $0\\n"; print floor(3.7), sum(1..10), "\\n"; print strftime('%H:%M %Z', localtime), "\\n";
print "Name? "; my $n = <STDIN>; chomp $n; print "Hi $n\\n";
open my $f, '>', 'o.txt' or die $!; print $f "ciao\\n"; close $f; open $f, '<', '../data.txt' or die "$!"; print <$f>;
use lib 'lib'; use Dog; print Dog->new('Rex')->bark(2), "\\n"; print while <DATA>;
printf "%.2f %s\\n", 3.14159, "è"; my $x = eval { die { code => 5 } } || $@->{code}; print "$x\\n"; warn "attento";
__DATA__
uno
due
`, 'p/lib/Dog.pm': `package Dog;\nsub new { my ($c, $n) = @_; return bless { name => $n }, $c }\nsub bark { my ($self, $n) = @_; return ("bau " x $n) . $self->{name} }\n1;\n`, 'data.txt': 'dati\n' }, 'a.pl', { dir: 'p', in: ['Ada'], args: ['x', 'y'] });
await R('die', { 'a.pl': `use strict;\nsub f { die "boom" }\nwarn "w";\nf();\n` }, 'a.pl');
await R('syntax', { 'a.pl': `use strict;\nmy $a = 1\nmy $b = 2;\n$c = 3;\n` }, 'a.pl');
await R('exit, module', { 'a.pl': `use Foo;\n`, 'lib/Foo.pm': '1;' }, 'a.pl');
await R('exit', { 'a.pl': `print "x\\n"; exit 3;` }, 'a.pl');
await R('check', { 'a.pl': `print "x\\n";` }, 'a.pl', { more: { check: true } });
await R('code', {}, '', { more: { code: 'print 6*7, "\\n"' } });
await R('repl', {}, '', { in: ['my $x = 5', '$x * 2', 'my @l = (1,2,3); @l', 'sub f {', '  return $_[0] + 1', '}', 'f(4)', '1 +', ')', 'die "no"', 'print "ciao\\n"', 'use List::Util "max"; max(3, 9)', 'exit'], more: { repl: true } });
await D('steps', { 'a.pl': `use strict; use warnings;
my $n = 3; my @l = (1, 'due', [3]); my %h = (k => { x => 1.5 });
sub add {
    my ($a, $b) = @_;
    my $c = $a + $b;
    return $c;
}
my $t = 0;
for my $i (1 .. 2) {
    $t = add($t, $i);
}
my $f = sub { my $q = shift; return $q * $n };
print $f->($t), "\\n";
if ($t > 2) { print "big\\n" } else { print "small\\n" }
my $o = bless { name => 'Rex', re => qr/a+/i }, 'Dog';
our $g = 7;
$main::pk = "v";
print "fine\\n";
` }, 'a.pl', {}, Array(40).fill('into'));
await D('breakpoints', { 'p/a.pl': `use strict; use lib 'lib'; use M;
my $s = 0;
for (my $i = 0; $i < 300000; $i++) { $s += $i }
print "$s\\n";
print M::sq(5), "\\n";
my $e = eval { M::bad(); 1 }; print "err $@";
my @r = map { $_ * 2 } 1 .. 3;
die "fine";
`, 'p/lib/M.pm': `package M;\nuse strict;\nsub sq {\n  my $x = shift;\n  my $y = $x * $x;\n  return $y;\n}\nsub bad { die "male\\n" }\n1;\n` }, 'a.pl', { 'p/a.pl': [4, 7], 'p/lib/M.pm': [5] }, ['eval:$s + 1', 'watches:["$s","@r","$zz"]', 'eval:$s = 9', 'eval:nope(', 'eval:(1, "a")', 'eval:die "x"', 'over', 'continue', 'eval:$x = 6', 'over', 'back', 'over', 'out', 'continue', 'continue'], { dir: 'p' });
await D('the same name in many functions', { 'a.pl': `use strict;
sub one { my ($self, $q) = @_;
  $self->{n} += $q;
  return $self }
sub two { my ($self) = @_;
  return $self->{n} }
my $o = { n => 1 };
one($o, 2); print two($o), "\\n";
` }, 'a.pl', { 'a.pl': [3, 6] }, ['continue', 'continue']);
await D('recursion and stop', { 'a.pl': `sub fib { my $n = shift; return $n if $n < 2; return fib($n - 1) + fib($n - 2) }\nprint fib(18), "\\n";\n$x = 1; @y = (1);\nprint "no\\n";` }, 'a.pl', { 'a.pl': [2, 4] }, ['over', 'over', 'stop']);
process.exit(0);
