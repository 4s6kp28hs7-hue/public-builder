# The debugger of Perl in Idle Pro (perl -d with PERL5DB="BEGIN { require '/.idle/boot.pl' }") and its interactive mode
# (perl /.idle/boot.pl). Everything is in package DB: there eval sees the variables of the program where it stopped.
package DB;
no strict; no warnings;
use Scalar::Util ();

our ($single, $signal, $trace, $sub, %sub, @args);
our ($last, $rest) = ('', '');
our ($out, $in, $fast, $far, %had, %names, %seen, %marks, $busy, $base);

BEGIN {
    # lines and names of the functions, but no DB::sub around every call
    $^P = 0x2 | 0x10 | 0x200 if $^P;
}

sub json {
    my $v = shift;
    return 'null' unless defined $v;
    return '[' . join(',', map { json($_) } @$v) . ']' if ref $v eq 'ARRAY';
    return '{' . join(',', map { json($_) . ':' . json($v->{$_}) } sort keys %$v) . '}' if ref $v eq 'HASH';
    return $$v if ref $v eq 'SCALAR';                   # a number as it is
    utf8::encode($v) if utf8::is_utf8($v);
    $v =~ s/([\x00-\x1f"\\])/sprintf '\\u%04x', ord $1/ge;
    return '"' . $v . '"';
}
sub told { my ($k, $v) = @_; my $s = $k . json($v) . "\n"; syswrite $out, $s; }
# a file as it's called in the app: its path from the open folder
our %clean;
sub clean {
    my $f = shift;
    return $clean{$f} //= do {
        my @l;
        for my $x (split m{/}, $f =~ m{^/} ? $f : "$ENV{IDLE_DIR}/$f") { if ($x eq '..') { pop @l } elsif ($x ne '' && $x ne '.') { push @l, $x } }
        join '/', @l;
    };
}

# what is shown of a value
sub quote {
    my $s = shift;
    return 'undef' unless defined $s;
    return $s if $s =~ /^-?(?:0|[1-9]\d{0,17})(?:\.\d+)?(?:[eE][-+]?\d+)?$/ || $s =~ /^-?(?:Inf|NaN)$/;
    my $cut = length $s > 300;
    $s = substr $s, 0, 300 if $cut;
    $s =~ s/([\\"])/\\$1/g; $s =~ s/\n/\\n/g; $s =~ s/\t/\\t/g; $s =~ s/\r/\\r/g; $s =~ s/([\x00-\x1f])/sprintf '\\x%02x', ord $1/ge;
    return '"' . $s . '"' . ($cut ? '…' : '');
}
sub many {
    my ($open, $close, $n, $f) = @_;
    my $s = '';
    for (my $i = 0; $i < $n; $i++) {
        if ($i >= 100 || length $s > 600) { $s .= ', …'; last }
        $s .= ($i ? ', ' : '') . $f->($i);
    }
    return $open . $s . $close;
}
sub hash { my ($h, $d) = @_; my @k = sort { $a cmp $b } keys %$h; keys %$h; many('{', '}', scalar @k, sub { my $k = $k[$_[0]]; ($k =~ /^[A-Za-z_]\w*$/ ? $k : quote($k)) . ' => ' . show($h->{$k}, $d + 1) }) }
sub list { my ($l, $d) = @_; many('[', ']', scalar @$l, sub { show($l->[$_[0]], $d + 1) }) }
sub show {
    my ($v, $d) = @_;
    return quote($v) unless ref $v;
    $d ||= 0;
    my $t = Scalar::Util::reftype($v); my $c = Scalar::Util::blessed($v);
    if ($c && $c eq 'Regexp') { my $x = "$v"; return "qr/$2/$1" if $x =~ /^\(\?\^?u?([a-z]*):(.*)\)$/s }
    my $name = $c ? "$c " : '';
    return $name . ($t eq 'ARRAY' ? '[…]' : $t eq 'HASH' ? '{…}' : lc $t) if $d > 4;
    return $name . list($v, $d) if $t eq 'ARRAY';
    return $name . hash($v, $d) if $t eq 'HASH';
    return $name . 'sub {…}' if $t eq 'CODE';
    return $name . '\\' . show($$v, $d + 1) if $t eq 'SCALAR' || $t eq 'REF' || $t eq 'LVALUE' || $t eq 'VSTRING';
    return $name . 'file handle' if $t eq 'GLOB' || $t eq 'IO';
    return $name . lc $t;
}
sub kind { my $v = shift; my $c = Scalar::Util::blessed($v); return $c if $c; return ref $v if ref $v; return defined $v ? '' : '' }
# a variable: [name, type, value] from its reference
sub row {
    my ($n, $r) = @_;
    my $s = substr $n, 0, 1;
    # tied variables can fail
    return eval { $s eq '@' ? [$n, 'array', list($r, 0)] : $s eq '%' ? [$n, 'hash', hash($r, 0)] : [$n, kind($$r), show($$r)] } || [$n, '', "can't be shown"];
}

# the names declared in a file with my, our, state, or in a signature: [name, line]
sub names {
    my $f = shift;
    return $names{$f} if $names{$f};
    my (@l, %had);
    local *src = $main::{"_<$f"};
    my $n = 0;
    for my $line (@src) {
        my $s = defined $line ? $line : '';
        while ($s =~ /\b(?:my|our|state)\s*(?:[A-Z][\w:]*\s+)?(\([^)]*\)|[\$\@%]\w+)/g) { my $x = $1; push @l, [$_, $n] for $x =~ /[\$\@%][A-Za-z_]\w*/g; }
        if ($s =~ /\bsub\b\s*(?:[\w:]+)?\s*(?::\s*\w+\s*)*\(([^)]*[\$\@%]\w[^)]*)\)/) { my $x = $1; push @l, [$_, $n] for $x =~ /[\$\@%][A-Za-z_]\w*/g; }
        $n++;
    }
    return $names{$f} = \@l;
}

sub depth { my $d = 1; $d++ while caller($d); return $d - 1 }

# the frames of the program: [name, line, file]
sub frames {
    my @s; my @c; my $i = 1;
    my ($file, $line) = @_;
    while (@c = caller($i++)) {
        my $n = $c[3];
        next if $n =~ /^DB::/;
        if ($n eq '(eval)') { $file = $c[1]; $line = $c[2]; next }      # an eval { } is a part of its function
        $n =~ s/^main:://; $n =~ s/__ANON__\[.*:(\d+)\]$/sub {…}/;
        push @s, [$n, \"$line", clean($file)] if @s < 100;
        ($file, $line) = ($c[1], $c[2]);
    }
    push @s, ['main', \"$line", clean($file)];
    return \@s;
}

sub snapshot {
    my ($pack, $file, $line) = @_;
    my (@locals, @globals);
    my @me; my $i = 1;
    { package DB; while (@me = caller($i++)) { last if $me[3] ne 'DB::DB' && $me[3] ne '(eval)' && $me[3] !~ /^DB::/ } }
    my @given; eval { @given = @args if @me && $me[4]; 1 } or @given = ();       # @DB::args can hold values already gone
    my ($from, $to) = (0, 1e9);
    ($from, $to) = ($1, $2) if @me && defined $sub{$me[3]} && $sub{$me[3]} =~ /:(\d+)-(\d+)$/;
    # which names can be seen on this line: asked to perl once
    my $key = "$file:$line";
    my $can = $seen{$key};
    unless ($can) {
        $can = []; my %got;
        # declared in this function too: a local, also when another function after this one has the same name
        my %here = map { $_->[0] => 1 } grep { $_->[1] >= $from && $_->[1] <= $to } @{names($file)};
        for my $x (reverse @{names($file)}) {
            my ($n, $at) = @$x;
            next if $got{$n}++;
            my $ok = eval "package $pack; use strict 'vars'; no warnings; \\$n; 1";
            unshift @$can, [$n, $here{$n}] if $ok;
        }
        $seen{$key} = $can;
    }
    if (@$can) {
        my @r = eval "package $pack; no strict; no warnings; (" . join(',', map { '\\' . ($_->[0] =~ /^[\@%]/ ? $_->[0] : $_->[0]) } @$can) . ')';
        for my $k (0 .. $#$can) { push @{ $can->[$k][1] || !@me ? \@locals : \@globals }, row($can->[$k][0], $r[$k]) if ref $r[$k] && !($can->[$k][0] =~ /^\$[ab]$/ && !defined ${$r[$k]}) }
    }
    push @locals, ['@_', 'array', list(\@given, 0)] if @me && @given;
    # the package variables of the program, and $_
    push @globals, row('$_', \$main::_) if defined $main::_;
    for my $n (sort grep { !$had{$_} && /^[A-Za-z]\w*$/ } keys %main::) {
        my $g = \$main::{$n}; next unless ref $g eq 'GLOB';
        push @globals, row("\$$n", *{$g}{SCALAR}) if defined ${*{$g}{SCALAR}};
        push @globals, row("\@$n", *{$g}{ARRAY}) if *{$g}{ARRAY} && @{*{$g}{ARRAY}};
        push @globals, row("%$n", *{$g}{HASH}) if *{$g}{HASH} && %{*{$g}{HASH}};
        last if @globals > 80;
    }
    my $st = frames($file, $line); my $d = depth();
    return { file => clean($file), line => \"$line", func => $st->[0][0], depth => \"$d", raw => \"$raw", locals => \@locals, globals => \@globals, stack => $st };
}

# at full speed perl itself stops only on the lines of the breakpoints
sub mark {
    my $on = shift;
    for my $f (keys %marks) {
        for my $g (grep { clean(substr $_, 2) eq $f } grep { /^_</ } keys %main::) {
            local *dbline = $main::{$g};
            for my $n (@{ $marks{$f} }) { next unless defined $dbline[$n] && $dbline[$n] != 0; if ($on) { $dbline{$n} = 1 } else { delete $dbline{$n} } }
        }
    }
}

# not <$in>: perl would write "<$in> line 5" in the messages of the program
sub answer {
    while ($rest !~ /\n/) { my $n = sysread $in, my $x, 65536; return undef unless $n; $rest .= $x }
    $rest =~ s/^(.*?)\n//s; return $1;
}

sub DB {
    my ($pack, $file, $line) = caller;
    return if $busy || $file =~ m{^(?:/perl/|/\.idle/|\(eval)} || ${^GLOBAL_PHASE} eq 'START';
    if ($fast) {
        my $here = $far{clean($file)};
        return unless $here && $here->{$line} || $far >= 0 && !caller($far);
    }
    local ($@, $!, $,, $/, $\, $^W) = ($@, $!, undef, "\n", undef, 0);
    local $busy = 1; local $SIG{__DIE__}; local $SIG{__WARN__} = sub { };
    if ($fast) { mark(0); $fast = 0; $single = 1; $last = '' }
    $raw = 0; $raw++ while caller($raw);
    # the other statements of a line that was already told
    my $now = "$file:$line:$raw"; return if $now eq $last; $last = $now;
    told('L', snapshot($pack, $file, $line));
    while (defined(my $r = answer())) {
        return if $r eq 'go';
        if ($r eq 'stop') { $| = 1; close STDOUT; require POSIX; POSIX::_exit(0) }
        if ($r =~ s/^fast:\t//) {
            my @p = split /\t/, $r, -1; $far = shift @p; %far = (); %marks = ();
            while (@p > 1) { my ($f, $l) = splice @p, 0, 2; my @n = split /,/, $l; $far{$f} = { map { $_ => 1 } @n }; $marks{$f} = \@n; }
            $fast = 1;
            # going back to a function that is being stepped: every line is looked at
            if ($far < 0) { mark(1); $single = 0 }
            return;
        }
        next unless $r =~ s/^eval://;
        utf8::decode($r) if $^H{utf8};
        my @v = eval "package $pack; no strict; no warnings; $r\n";
        if ($@) { my $m = $@; $m = show($m) if ref $m; $m =~ s/ at \(eval \d+\)(?:\[[^\]]*\])? line \d+\.?.*//s; chomp $m; told('V', [$m, \'true', undef]); next }
        my $s = $r =~ /^\s*[\@%]\w+\s*$/ ? do { my $x = eval "package $pack; no strict; \\$r"; (row($r, $x))->[2] } : @v == 1 ? show($v[0]) : '(' . join(', ', map { show($_, 1) } @v[0 .. ($#v > 99 ? 99 : $#v)]) . ')';
        told('V', [$s, \'false', snapshot($pack, $file, $line)]);
    }
}

if ($^P) {
    open $out, '>', '/.idle/ch'; open $in, '<', '/.idle/ch';
    require strict; require warnings; require POSIX;
    %had = map { $_ => 1 } keys %main::;
    $had{$_} = 1 for qw(a b ENV INC ARGV ARGVOUT STDIN STDOUT STDERR DATA);
    $single = 1;
} else {
    # the interactive mode: perl alone. my $x becomes $x, so the variables stay
    package main;
    $| = 1;
    my $buf = '';
    while (1) {
        print $buf eq '' ? 'perl> ' : '....> ';
        my $l = <STDIN>;
        last if !defined $l || $buf eq '' && $l =~ /^\s*(?:exit|quit|q)\s*;?\s*$/;
        $buf .= $l;
        next if $buf eq '' || $buf =~ /^\s*$/ && ($buf = '', 1);
        (my $code = $buf) =~ s/^(\s*)(?:my|our|state)\b/$1/mg;
        my @v = eval "no strict; no warnings; use feature ':5.42'; $code";
        if ($@) {
            my $m = $@;
            next if $l =~ /\S/ && $m =~ /at EOF|Missing right curly|Can't find string terminator/;     # an open block: more lines
            $m = DB::show($m) if ref $m;
            $m =~ s/ at \(eval \d+\) line \d+(?=[.,])//g; print $m =~ /\n$/ ? $m : "$m\n";
        } elsif (@v && $code !~ /^\s*(?:print|printf|say|sub|package|for|foreach|while|if|unless)\b/) {
            print '=> ', (@v == 1 ? DB::show($v[0]) : '(' . join(', ', map { DB::show($_, 1) } @v) . ')'), "\n";
        }
        $buf = '';
    }
}
1;
