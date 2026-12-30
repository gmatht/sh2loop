#!/usr/bin/env perl
# check_ast.pl — AST-structure regression tests for the sh2perl parser.
#
# The estree repair worker has fixed several corpus tests by patching
# ARTIFACTS of the lexer/parser in the transform stage (transform_cmd in
# shir.rs / estree.rs). Some of those patches paper over structural gaps
# that the RAW parser AST cannot express. This script pins those properties
# so the gaps are visible in the workspace and stay tracked:
#
#   * `echo x $$` (a separate PID argument) must be distinguishable from
#     `echo x$$` (PID glued inside the word). Today the parser cuts `$$` off
#     the end of a word, so both arrive as [Literal, Variable("$")] — the
#     transform then rejoins both, miscompiling `echo x $$` to `echo x$$`.
#   * `echo 'a'\''b'` (bash joins to `a'b`) and `echo x \''y'` (bash keeps
#     two words `x 'y`) arrive with the SAME AST shape; the transform merges
#     both, miscompiling the second.
#
# KNOWN LIMITATIONS ARE FAILURES. The guardrail is "never bless a transpiler
# bug": these are real parser gaps producing wrong output (or an AST that
# cannot express the construct), so the script exits non-zero while any is
# present — the count decreases only when a parser/transform fix lands (the
# case then prints RESOLVED and moves out of @known_limitations).
#
# Usage: harness/check_ast.pl     (builds otranspilerl-cli + dump_ast if missing)
#
# `dump_ast` is `sh2perl/src/bin/dump_ast.rs` (auto-discovered, no [[bin]]
# needed). It was deleted with the debashc dump-bins layer (sh2perl 4d5d2d2c6)
# and nothing noticed for months: the script died at its own build step, so
# every `ast_*` case below was UNRUN rather than passing. If this script exits
# 2 with "cargo build (dump_ast) failed", that is what happened again — restore
# the bin, do not delete the cases.

use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Temp qw(tempdir);

$| = 1;

# Both sides must sort a glob the same way: bash uses the LOCALE's collation,
# while the estree runtime's `globExpand` (harness/sh2-namespace.mjs) sorts by
# bytes. Under this box's locale the two disagree as soon as a directory holds
# more than the two files a case creates — measured: in the workspace root bash
# orders `allowed_qx_calls.txt` before `a.txt` and the runtime orders it after,
# so `beh_singlequote_glob_literal` was comparing collations instead of the
# quoting it is about. C is the collation the rest of the gates already assume
# (PLAN's "LC_ALL=C name-for-name diff").
$ENV{LC_ALL} = 'C';

my $root = dirname(dirname(abs_path($0)));   # workspace root (this script lives in harness/)
my $sh2perl = "$root/sh2perl";
# the CLI is the WORKSPACE crate (sh2loop/otranspilerl); dump_ast is a
# bin of the sh2perl core crate.
my $otranspilerl_cli = "$root/otranspilerl/target/debug/otranspilerl-cli";
my $dump_ast = "$sh2perl/target/debug/dump_ast";

# ---- build the tools if missing -------------------------------------
if (!-x $otranspilerl_cli) {
    system("cargo", "build", "--manifest-path", "$root/otranspilerl/Cargo.toml",
           "--bin", "otranspilerl-cli") == 0
        or die "cargo build (otranspilerl-cli) failed\n";
}
if (!-x $dump_ast) {
    system("cargo", "build", "--manifest-path", "$sh2perl/Cargo.toml",
           "--bin", "dump_ast") == 0
        or die "cargo build (dump_ast) failed\n";
}

# ---- helpers ---------------------------------------------------------
sub run_bash {
    my ($src) = @_;
    my $dir = tempdir(CLEANUP => 1);
    my $f = "$dir/in.sh";
    open my $fh, '>', $f or die "write $f: $!";
    print $fh "$src\n";
    close $fh;
    # Run IN the case's directory: `touch a.txt b.txt; echo *.txt` must glob the
    # files it just made, not whatever the workspace root happens to hold (and
    # the old cwd dropped `a.txt`/`b.txt` into the workspace, ignored by
    # .gitignore so no one noticed).
    my $out = `cd "$dir" && timeout 15 bash "$f" 2>/dev/null`;
    return ($out, $dir);
}

sub run_estree {
    my ($src) = @_;
    my $dir = tempdir(CLEANUP => 1);
    my $f = "$dir/in.sh";
    open my $fh, '>', $f or die "write $f: $!";
    print $fh "$src\n";
    close $fh;
    # The RENDER is the step that resolves a glob, so it must see the same
    # directory the program will run in (and `cd` there means the CLI cannot
    # find the workspace by walking up — pin OTRANSPILER_ROOT, the documented
    # override in otranspilerl/src/lib.rs).
    my $json = `cd "$dir" && OTRANSPILER_ROOT="$root" "$otranspilerl_cli" --target estree "$f" 2>/dev/null`;
    open my $of, '>', "$dir/out.json" or die "write: $!";
    print $of $json;
    close $of;
    my $out = `cd "$dir" && node "$root/harness/estree-runner.mjs" "$dir/out.json" --source "$f" 2>/dev/null`;
    return ($out, $dir);
}

# PID values differ between the bash and node processes: normalize.
sub norm {
    my ($s) = @_;
    $s =~ s/\d+/PID/g;
    return $s;
}

sub dump_ast_for {
    my ($src) = @_;
    my $dir = tempdir(CLEANUP => 1);
    my $f = "$dir/in.sh";
    open my $fh, '>', $f or die "write $f: $!";
    print $fh "$src\n";
    close $fh;
    return `$dump_ast $f 2>/dev/null`;
}

# ---- case table ------------------------------------------------------
# kind: 'ast' -> inspect the RAW parser AST via dump_ast
#       'beh' -> run bash and the estree pipeline, compare normalized stdout
# A case failing today that documents a real parser gap belongs in
# @known_limitations — it still counts as a FAILURE and trips the exit code,
# but is reported with the KNOWN AST GAP marker so it is distinguishable
# from an unexpected regression.

# Tracked parser gaps — ALL count as failures (exit 1). A fix flips a case
# to RESOLVED; remove it from this list when that happens.
my @known_limitations = qw();

my @cases = (
    # --- `$$` must stay inside the word it was written in -------------
    {
        name => 'ast_dollardollar_arg_boundary',
        kind => 'ast',
        src  => 'echo x $$',
        check => sub {
            my $d = shift;
            # two separate args: Literal("x"), Variable("$")
            return scalar(() = $d =~ /^WORD:/mg) == 2
                && $d =~ /Literal\("x"/ && $d =~ /Variable\("\$"/;
        },
    },
    {
        name => 'ast_dollardollar_word_internal',
        kind => 'ast',
        src  => 'echo x$$',
        check => sub {
            my $d = shift;
            # DESIRED: ONE arg — an interpolation ("x" + $$ inside the word).
            # Today the parser cuts `$$` off the end: TWO args
            # [Literal("x"), Variable("$")] — indistinguishable from the
            # spaced form above. Known limitation.
            return scalar(() = $d =~ /^WORD:/mg) == 1
                && $d =~ /StringInterpolation/;
        },
    },
    {
        name => 'ast_redirect_dollardollar_stays_in_target',
        kind => 'ast',
        src  => 'echo hi > /tmp/t.$$',
        check => sub {
            my $d = shift;
            # DESIRED: `$$` stays part of the redirect TARGET (as an
            # interpolation part); the command's args list must contain NO
            # Variable("$").
            my ($args) = $d =~ /args: \[([^\]]*)\]/;
            return defined $args && $args !~ /Variable\("\$"/;
        },
    },
    # --- escaped-quote join artifacts --------------------------------
    {
        name => 'ast_escaped_quote_fused_word',
        kind => 'ast',
        src  => "echo 'a'\\''b'",
        check => sub {
            my $d = shift;
            # DESIRED: ONE word `a\'b` — the parser fuses the adjacent
            # single-quote + escaped-quote + single-quote fragments (bash:
            # `'a'\''b'` is the single word `a'b`). The renderers unescape
            # the `\'` to `'`.
            return scalar(() = $d =~ /^WORD:/mg) == 1
                && $d =~ /Literal\("a\\\\'b"/;
        },
    },
    {
        name => 'ast_escaped_quote_word_start',
        kind => 'ast',
        src  => "echo \\''a'",
        check => sub {
            my $d = shift;
            # ONE arg, a literal STARTING with the escaped-quote artifact
            # (no predecessor to merge into — must survive as-is).
            return scalar(() = $d =~ /^WORD:/mg) == 1
                && $d =~ /Literal\("\\\\'a"/;
        },
    },
    # --- LongOption `${...}` artifact ---------------------------------
    {
        name => 'ast_longoption_dollar_brace_artifact',
        kind => 'ast',
        src  => 'echo --x="${X}"',
        check => sub {
            my $d = shift;
            # ONE arg, the raw parse now carries the interpolation itself
            # (bb5249d moved the LongOption re-split INTO the parser: the
            # lexer merges `--x="${X}"` to raw text and
            # parse_string_interpolation_from_literal scans it into parts,
            # so the expansion runs with no transform dependence). Pin the
            # current shape: the interpolation with the literal prefix and
            # a live ParameterExpansion part — the old merged-literal
            # artifact (`Literal("--x=${X}")` — expansion lost, printed
            # as `\${X}`) is what parse-longoption-with-dollar.sh guards.
            return scalar(() = $d =~ /^WORD:/mg) == 1
                && $d =~ /StringInterpolation/
                && $d =~ /Literal\("--x="/
                && $d =~ /ParameterExpansion\(ParameterExpansion \{ variable: "X"/;
        },
    },
    # --- general mid-word `$`-fusion (fixed with the `$$` bug) ---------
    {
        name => 'ast_dollar_var_word_internal',
        kind => 'ast',
        src  => 'echo pre$var',
        check => sub {
            my $d = shift;
            # `pre$var` is ONE word (interpolation) — the old parser split
            # mid-word `$`-expansions into separate args (same bug as `$$`).
            return scalar(() = $d =~ /^WORD:/mg) == 1
                && $d =~ /StringInterpolation/;
        },
    },
    {
        name => 'beh_dollar_var_glued',
        kind => 'beh',
        src  => 'X=z; echo a$X b',
        check => sub {
            my ($b, $e) = @_;
            return $b eq $e;
        },
    },
    {
        name => 'beh_dollar_brace_glued',
        kind => 'beh',
        src  => 'X=z; echo a${X}b',
        check => sub {
            my ($b, $e) = @_;
            return $b eq $e;
        },
    },
    {
        name => 'beh_dollar_default_operator_glued',
        kind => 'beh',
        src  => 'v=z; echo a${v:-d}b',
        check => sub {
            my ($b, $e) = @_;
            # guard: the fusion must never DISCARD the ${...} expansion
            # (a missed merge previously dropped it, printing `a b`).
            return $b eq $e;
        },
    },
    {
        name => 'beh_cmdsub_glued',
        kind => 'beh',
        src  => 'echo a$(true)b',
        check => sub {
            my ($b, $e) = @_;
            return $b eq $e;
        },
    },
    {
        name => 'beh_singlequote_glob_literal',
        kind => 'beh',
        src  => "touch a.txt b.txt; echo '*.txt'; echo *.txt",
        check => sub {
            my ($b, $e) = @_;
            # `'*.txt'` is LITERAL (bash never globs single-quoted text);
            # bare `*.txt` globs. The parser must preserve quote state so
            # the glob tagger can tell them apart.
            return $b eq $e;
        },
    },
    {
        name => 'beh_singlequote_longoption_literal',
        kind => 'beh',
        src  => q{X=test; echo '--x=${X}'},
        check => sub {
            my ($b, $e) = @_;
            # single-quoted `${...}` text is literal — never split/expanded
            # (the bare LongOption artifact `--x="${X}"` IS expanded; this
            # quoted form must NOT be).
            return $b eq $e;
        },
    },
    {
        name => 'beh_dollardollar_slash_suffix',
        kind => 'beh',
        src  => 'echo x$$/suf',
        check => sub {
            my ($b, $e) = @_;
            return norm($b) eq norm($e);
        },
    },
    # --- behavioral (bash vs estree, PID-normalized) -----------------
    {
        name => 'beh_dollardollar_spaced_pid',
        kind => 'beh',
        src  => 'echo x $$',
        check => sub {
            my ($b, $e) = @_;
            # bash: `x PID` (two words). DESIRED estree identical — today
            # the transform rejoins to `xPID`. Known limitation.
            return norm($b) eq norm($e);
        },
    },
    {
        name => 'beh_dollardollar_internal',
        kind => 'beh',
        src  => 'echo x$$',
        check => sub {
            my ($b, $e) = @_;
            return norm($b) eq norm($e);
        },
    },
    {
        name => 'beh_escaped_quote_merge',
        kind => 'beh',
        src  => "echo 'a'\\''b'",
        check => sub {
            my ($b, $e) = @_;
            return $b eq $e;
        },
    },
    {
        name => 'beh_escaped_quote_midword',
        kind => 'beh',
        src  => "echo x \\''y'",
        check => sub {
            my ($b, $e) = @_;
            # bash: `x 'y` (two words). Today the merge glues them: `x'y`.
            # Known limitation — the AST shape is identical to the legit
            # `'a'\''b'` merge above.
            return $b eq $e;
        },
    },
    {
        name => 'beh_longoption_expansion',
        kind => 'beh',
        src  => 'X=test; echo --x="${X}"',
        check => sub {
            my ($b, $e) = @_;
            return $b eq $e;
        },
    },
    {
        name => 'beh_singlequote_literal_brace',
        kind => 'beh',
        src  => "echo '\${x}'",
        check => sub {
            my ($b, $e) = @_;
            return $b eq $e;
        },
    },
    {
        name => 'beh_unterminated_param_parse_error',
        kind => 'beh',
        src  => 'echo "${var:?unset"',
        check => sub {
            my ($b, $e) = @_;
            # bash parse error: empty stdout; the emitted program must not
            # print the lexer artifact text — also empty.
            return $b eq '' && $e eq '';
        },
    },
    {
        name => 'beh_redirect_pid_target',
        kind => 'beh',
        src  => 'echo hi > /tmp/check_ast_t.$$',
        check => sub {
            my ($b, $e) = @_;
            # both must create /tmp/check_ast_t.<pid> ($$ inside the target)
            return $b eq '' && $e eq ''
                && scalar(grep { /check_ast_t\.\d+$/ } glob('/tmp/check_ast_t.*')) == 2;
        },
    },
);

# ---- run -------------------------------------------------------------
my (%known, %ok);
@known{@known_limitations} = (1) x @known_limitations;

my ($pass, $fail, $limit, $resolved) = (0, 0, 0, 0);
for my $c (@cases) {
    my $res;
    if ($c->{kind} eq 'ast') {
        my $d = dump_ast_for($c->{src});
        $res = $c->{check}->($d) ? 1 : 0;
    } else {
        my ($b, $bd) = run_bash($c->{src});
        my ($e, $ed) = run_estree($c->{src});
        $res = $c->{check}->($b, $e) ? 1 : 0;
    }

    if ($res) {
        if ($known{$c->{name}}) {
            printf "RESOLVED (remove from \@known_limitations): %s\n", $c->{name};
            $resolved++;
        } else {
            printf "PASS: %s\n", $c->{name};
            $pass++;
        }
    } else {
        if ($known{$c->{name}}) {
            printf "** KNOWN AST GAP (counts as FAILURE): %s\n", $c->{name};
            $limit++;
        } else {
            printf "FAIL: %s\n", $c->{name};
            $fail++;
        }
    }
}

unlink glob('/tmp/check_ast_t.*');

my $total_fail = $fail + $limit;
print "\n--- summary: $pass passed, $total_fail FAILED ($fail unexpected, $limit known AST gaps), $resolved resolved\n";

# ---- gap trend -------------------------------------------------------
# The guard is hard-fail, and the known-gap list is empty, so the failure mode
# is not a blessed gap: it is the whole gate being muted when it goes red, or
# cases quietly disappearing (this script once died at its own build step and
# every ast_* case went UNRUN instead of failing). Record the case count and
# the gap count, and say what moved since the recorded run.
my $cases_n = scalar @cases;
my $base_path = "$root/harness/check_ast-baseline.json";
my ($prev_cases, $prev_known);
if (open my $bf, '<', $base_path) {
    local $/;
    my $j = <$bf> // '';
    close $bf;
    $prev_cases = $1 if $j =~ /"cases"\s*:\s*(\d+)/;
    $prev_known = $1 if $j =~ /"known"\s*:\s*(\d+)/;
}
if ($ENV{CHECK_AST_UPDATE}) {
    open my $f, '>', $base_path or die "write $base_path: $!";
    printf $f "{\"cases\":%d,\"known\":%d,\"unexpected\":%d}\n", $cases_n, $limit, $fail;
    close $f;
    print "check_ast: baseline updated (cases=$cases_n known_gaps=$limit)\n";
} elsif (defined $prev_cases) {
    my $dc = $cases_n - $prev_cases;
    my $dk = $limit - ($prev_known // 0);
    printf "check_ast: trend cases %+d (%d total), known gaps %+d (%d total)\n", $dc, $cases_n, $dk, $limit;
    if ($dk > 0) {
        print "check_ast: GAP GROWTH — $dk known AST gap(s) newly blessed; the list must shrink, never grow\n";
    }
    if ($dc < 0) {
        print "check_ast: WARNING — $cases_n cases vs a recorded $prev_cases: cases were REMOVED, so coverage shrank\n";
    }
}
if ($total_fail > 0) {
    print "check_ast: FAIL — AST-structure gate red ($total_fail failures)\n";
    exit 1;
}
print "check_ast: OK\n";
exit 0;
