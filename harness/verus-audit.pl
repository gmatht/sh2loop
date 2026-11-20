#!/usr/bin/perl
# verus-audit.pl — cross-reference the transform / shIR file lists against the
# status table in VERUS.md, so the coverage numbers are AUDITED, not asserted.
#
# The audit's rules:
#
#   1. Every `src/transforms/*.rs` and `src/shir_passes/*.rs` file (mod.rs
#      excepted) must be CLASSIFIED as exactly one of:
#        - modelled      — some VERUS.md row names it (a model exists),
#        - isabelle      — proved in the Isabelle development instead,
#        - non-transform — not a rewrite pass at all (glue/registry/planner),
#        - gap           — a real rewrite with no proof yet (the backlog).
#      A file in none of these fails the audit: that is the case a new
#      transform (or a rename) produces, and the number in VERUS.md would be
#      stale until someone classifies it.
#
#   2. Every row whose target column names `transforms/<x>.rs` or
#      `shir_passes/<x>.rs` must name a file that EXISTS. A row left behind by
#      a rename fails the audit.
#
#   3. A file classified as isabelle / non-transform / gap must NOT also be
#      named by a row (that is a contradiction between the table and the
#      classification), and a modelled file must be named by a row.
#
# Exit 0 = the numbers below are the truth; exit 1 = they are not.
#
# Usage: harness/verus-audit.pl [--json] [--quiet]
#        (run from the workspace root)

use strict;
use warnings;
use File::Basename qw(basename);
use FindBin qw($Bin);
use File::Spec;

my $quiet = grep { $_ eq '--quiet' } @ARGV;
my $json  = grep { $_ eq '--json' } @ARGV;

my $root = File::Spec->catdir($Bin, File::Spec->updir);
my $sp   = File::Spec->catdir($root, 'sh2perl');
my $verus_md = File::Spec->catfile($root, 'VERUS.md');

# ---------------------------------------------------------------- classification
# Proved in the Isabelle development (docs/isabelle/, not Verus).
my %ISABELLE = map { $_ => 'proved in Isabelle (the not-Verus development)' }
    qw(arith_identity div_mod_pow2 for_recovery bigint_range);

# Not a rewrite at all: registry/plumbing/planner entries that live in the
# transform directory but do not rewrite a program.
my %NON_TRANSFORM = (
    'planner'          => 'dispatch/planning, no program rewrite',
    'sub'              => 'substitution helper module',
    'shir_native_stmt' => 'statement-shape helper, no rewrite',
    'context'          => 'PassContext plumbing, no rewrite',
    'metric'           => 'sh2.* tally (the commit signal), no rewrite',
    'transform'        => 'trait scaffolding for passes, no rewrite',
    'interval'         => 'interval ANALYSIS (numeric ranges), no program rewrite',
);

# Real rewrite laws with no proof yet — the measured backlog. Keep this list in
# step with VERUS.md's "registered transforms with no proof" paragraph; the
# audit fails if a file here is also named by a table row.
my %GAP = (
    'fbdev_gpu'           => 'needs the device-path → GpuOp payload contract',
    'fbdev_gpu_batch'     => 'needs the GpuOp verb/payload dispatch semantics',
    'fbdev_gpu_calls'     => 'needs the C fb_* primitive implementations',
    'fuse_fill_consume'   => 'needs a two-loop trace over one array',
    'grep_pcre'           => 'needs a PCRE↔ERE language-equivalence table',
    'loop_return_lift'    => 'needs a loop-iteration trace (flag+break)',
    'shir_pipeline_native'=> 'is per-backend native-command table, not a rewrite law',
    'string_accumulator'  => 'needs loop iterations (chunk-array marking)',
    'sync_ok_loops'       => 'sync_ok()/batch_ok() verdicts over whole statements',
    'text_ops_planner'    => 'per-backend manifest dispatch, not a program rewrite',
    'echo_fold'            => 'needs the full echo/printf flag table as a value model',
    'frontend_int_lift'    => 'needs the A2 verdict domain (who fills prog.var_types)',
    'scoped_hoist'         => 'needs the per-name read/write/escape census, not a local law',
    'split_fold'           => 'needs a non-emptiness domain for expr_nonempty()',
    'split_inplace'        => 'needs the C renderer buffer-reuse contract',
);

# Models that prove a pass whose SOURCE file has a different name — the
# fold/aggregate models and the table models. Every value is a model file that
# must exist under proofs/verus/.
my %COVER = (
    'affix_strip_fold'      => 'list_folds.rs',
    'append_to_store'       => 'append_store.rs',
    'arith_normalize'       => 'arith_folds.rs',
    'bc_float_clean'        => 'arith_folds.rs',
    'brace_fold'            => 'list_folds.rs',
    'builtin'               => 'builtin_lift.rs',
    'const_capture_fold'    => 'capture_folds.rs',
    'const_condition_elim'  => 'elim_trio.rs',
    'const_str_cmp_fold'    => 'const_cmp_folds.rs',
    'default_empty_fold'    => 'string_folds.rs',
    'else_if_flatten'       => 'elseif_flatten.rs',
    'i32_provable'          => 'i32_emit.rs',
    'interp_fold'           => 'string_folds.rs',
    'not_identity'          => 'not_folds.rs',
    'seq_range_for'         => 'seq_range.rs',
    'test_simplification'   => 'test_folds.rs',
    'text_capture_fold'     => 'capture_folds.rs',
    'text_ops'              => 'textop_folds.rs',
    'unreachable_after_exit'=> 'elim_trio.rs',
);

# Files that are a rewrite in shape but for which NO bash-side law exists.
# VERUS.md's non-law heading records the code fact for each.
my %NONLAW = (
    'frontend_types' => 'A2 verdict filter + std i64 parse: no rewrite law (see VERUS.md)',
);

# ---------------------------------------------------------------- file lists
sub rs_files {
    my ($dir) = @_;
    opendir(my $dh, $dir) or die "verus-audit: cannot read $dir: $!\n";
    my @out = sort grep { /\.rs$/ && $_ ne 'mod.rs' } readdir($dh);
    closedir($dh);
    return map { s/\.rs$//r } @out;
}

my @transforms = rs_files(File::Spec->catdir($sp, 'src', 'transforms'));
my @shir       = rs_files(File::Spec->catdir($sp, 'src', 'shir_passes'));

die "verus-audit: no transform files found under $sp\n" unless @transforms;

# ---------------------------------------------------------------- VERUS.md rows
open(my $fh, '<', $verus_md) or die "verus-audit: cannot read $verus_md: $!\n";
my (@rows, %mentioned, @stale);
while (my $line = <$fh>) {
    next unless $line =~ /^\|\s*`proofs\/verus\//;
    chomp $line;
    my @cols = split /\|/, $line;
    my $model  = $cols[1] // '';
    my $target = $cols[2] // '';
    $model =~ s/^\s+|\s+$//g;
    next unless $model =~ /`(proofs\/verus\/[^`]+)`/;
    my $model_path = $1;
    push @rows, { model => $model_path, target => $target };

    # every explicit path a row names must exist
    while ($target =~ m{(transforms|shir_passes)/([A-Za-z0-9_-]+)\.rs}g) {
        my ($kind, $name) = ($1, $2);
        my $dir = $kind eq 'transforms' ? 'src/transforms' : 'src/shir_passes';
        my $path = File::Spec->catfile($sp, split(m{/}, $dir), "$name.rs");
        push @stale, "$model_path -> $kind/$name.rs (no such file)"
            unless -f $path;
    }

    # backticked names count too (the fold/aggregate rows name several
    # targets that way); '-' is a name character here (`builtin-lift`)
    while ($target =~ /`([^`]+)`/g) {
        my $span = $1;
        $mentioned{$_} = 1 for ($span =~ /([A-Za-z][A-Za-z0-9_-]*)/g);
    }
}
close($fh);

# ---------------------------------------------------------------- classify
my (@modelled, @isabelle, @nontransform, @nonlaw, @gap, @unclassified, @contradiction);
my %covered;
my %by_group;   # group => { modelled, gap, isabelle, nontransform, nonlaw }
for my $group (['transforms', \@transforms], ['shir', \@shir]) {
    my ($label, $files) = @$group;
    for my $name (@$files) {
        my $cover = $COVER{$name};
        if ($cover && !-f File::Spec->catfile($sp, 'proofs', 'verus', $cover)) {
            push @stale, "cover map: $name -> proofs/verus/$cover (no such model)";
        }
        my $hit = ($mentioned{$name} || $cover) ? 1 : 0;
        if (!$mentioned{$name} && $cover) { $covered{$name} = $cover }
        my $cls = $ISABELLE{$name}     ? 'isabelle'
                : $NON_TRANSFORM{$name} ? 'nontransform'
                : $NONLAW{$name}       ? 'nonlaw'
                : $GAP{$name}          ? 'gap'
                : $hit                 ? 'modelled'
                :                        'unclassified';
        $by_group{$label}{$cls}++;
        if ($cls eq 'modelled')      { push @modelled, $name }
        elsif ($cls eq 'isabelle')   { push @isabelle, $name }
        elsif ($cls eq 'nontransform') { push @nontransform, $name }
        elsif ($cls eq 'nonlaw')       { push @nonlaw, $name }
        elsif ($cls eq 'gap')        { push @gap, $name }
        else                         { push @unclassified, "$label/$name" }
        # a deliberately-classified non-model must not also be named by a row
        if ($cls ne 'modelled' && $cls ne 'unclassified' && $hit) {
            push @contradiction, "$label/$name is classified '$cls' but VERUS.md names it";
        }
    }
}

my $total = @transforms + @shir;
my $ok = (!@unclassified && !@stale && !@contradiction);

if ($json) {
    printf qq({"total":%d,"modelled":%d,"isabelle":%d,"nontransform":%d,"nonlaw":%d,"gap":%d,"transforms":%d,"shir":%d,"ok":%s,"by_group":{"transforms":{"modelled":%d,"gap":%d,"isabelle":%d,"nontransform":%d,"nonlaw":%d},"shir":{"modelled":%d,"gap":%d,"isabelle":%d,"nontransform":%d,"nonlaw":%d}}}\n),
        $total, scalar @modelled, scalar @isabelle, scalar @nontransform, scalar @nonlaw,
        scalar @gap, scalar @transforms, scalar @shir, $ok ? 'true' : 'false',
        $by_group{transforms}{modelled}, $by_group{transforms}{gap},
        $by_group{transforms}{isabelle}, $by_group{transforms}{nontransform},
        $by_group{transforms}{nonlaw},
        $by_group{shir}{modelled}, $by_group{shir}{gap},
        $by_group{shir}{isabelle}, $by_group{shir}{nontransform},
        $by_group{shir}{nonlaw};
} elsif (!$quiet) {
    printf "verus-audit: %d files (%d transforms + %d shIR, mod.rs excluded)\n",
        $total, scalar @transforms, scalar @shir;
    printf "  modelled       %3d\n", scalar @modelled;
    printf "  isabelle       %3d  (%s)\n", scalar @isabelle, join(' ', @isabelle);
    printf "  non-transform  %3d  (%s)\n", scalar @nontransform, join(' ', @nontransform);
    printf "  non-law        %3d  (%s)\n", scalar @nonlaw, join(' ', @nonlaw);
    printf "  gap            %3d  (%s)\n", scalar @gap, join(' ', sort @gap);

    for my $g (qw(transforms shir)) {
        printf "  [%s] modelled %d, gap %d, isabelle %d, non-transform %d, non-law %d\n",
            $g, $by_group{$g}{modelled} // 0, $by_group{$g}{gap} // 0,
            $by_group{$g}{isabelle} // 0, $by_group{$g}{nontransform} // 0,
            $by_group{$g}{nonlaw} // 0;
    }
    printf "  unclassified     %d%s\n", scalar @unclassified,
        @unclassified ? '  ' . join(' ', @unclassified) : '';
    printf "  stale rows       %d%s\n", scalar @stale,
        @stale ? "\n    " . join("\n    ", @stale) : '';
    printf "  contradictions   %d%s\n", scalar @contradiction,
        @contradiction ? "\n    " . join("\n    ", @contradiction) : '';
    print $ok ? "OK: every file classified, every named file exists\n"
              : "FAIL: the table and the tree disagree (see above)\n";
}

exit($ok ? 0 : 1);
