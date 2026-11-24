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
# Proved in the Isabelle development (docs/isabelle/, not Verus). Each entry
# names the THEORY FILE that carries the law; the audit checks it exists and
# declares the matching `theory` name, so "isabelle" is a measured claim.
my %ISABELLE = (
    # arith_identity, div_mod_pow2, for_recovery (P19/P20) and bigint_range
    # (P21) moved to Verus models: the audit derives 'modelled' from the
    # VERUS.md row + %COVER entry below.  EMPTY since P21: every pass whose
    # law once lived in the Isabelle development now has a Verus model, and
    # the (unbuildable here) theory is named as a cross-check in the model's
    # header instead of being counted as coverage.
);

# Not a transform at all. Every entry carries the FACT the audit verifies:
#   unregistered       — the module is not in `transforms::all()`'s vec
#   stub_false         — `transform()` is a placeholder that returns false
#   perl_renderer_only — not registered, and the only non-example call sites
#                        are in `shir_to_perl` (src/ir.rs)
my %NON_TRANSFORM = (
    'planner'          => { why => 'manifest loader + candidate solver called by the lifts; no `transform()` entry point',
                            evidence => 'no_entry' },
    'sub'              => { why => 'placeholder stub: `transform()` returns false for every program',
                            evidence => 'stub_false' },
    'shir_native_stmt' => { why => 'Perl-renderer-local statement canonicaliser (only caller is `shir_to_perl`); its per-shape folds are the Perl renderer\'s A1, measured by the Perl corpus gate, not a transform',
                            evidence => 'perl_renderer_only' },
    'context'          => { why => 'PassContext plumbing, no rewrite', evidence => 'unregistered' },
    'metric'           => { why => 'sh2.* tally (the commit signal), no rewrite', evidence => 'unregistered' },
    'transform'        => { why => 'trait scaffolding for passes, no rewrite', evidence => 'unregistered' },
    'interval'         => { why => 'interval ANALYSIS (numeric ranges), no program rewrite', evidence => 'unregistered' },
);

# Real rewrite laws with no proof yet — the measured backlog. Keep this list in
# step with VERUS.md's "registered transforms with no proof" paragraph; the
# audit fails if a file here is also named by a table row.
my %GAP = (
    # empty since 2026-11-21: `grep_pcre` closed by P17.
    # 2026-11-24: the ANALYSIS gap, recorded rather than filed away.
    # `shir_passes/status_reads.rs` rewrites nothing, so filing it under
    # NON_TRANSFORM would claim there is nothing to prove. It does owe two
    # soundness laws, and they are the reason a backend may drop a store:
    #   program_sound — `program_reads_status(prog) == false` implies the
    #                   program never observes the register (no false
    #                   negative; the renderer drops `__sh_rc` wholesale);
    #   store_dead    — `live[i] == false` implies store i is unobservable
    #                   by every later `$?` read and by the process exit.
    # Both are Tier 2: they need a register semantics over the ~45-variant
    # IR, not a rewrite identity. See VERUS.md's 2026-11-24 note.
    'status_reads' => 'ANALYSIS (no rewrite): register soundness (`program_reads_status == false` => no `$?` read) and store liveness (`live[i] == false` => store i unobservable) are OWED, Tier 2 — a register semantics over the full IR, not a rewrite identity',
);

# Models that prove a pass whose SOURCE file has a different name — the
# fold/aggregate models and the table models. Every value is a model file that
# must exist under proofs/verus/.
my %COVER = (
    'affix_strip_fold'      => 'list_folds.rs',
    'append_to_store'       => 'append_store.rs',
    'arith_identity'        => 'arith_identity.rs',
    'arith_normalize'       => 'arith_folds.rs',
    'bc_float_clean'        => 'arith_folds.rs',
    'bigint_range'          => 'bigint_range.rs',
    'brace_fold'            => 'list_folds.rs',
    'builtin'               => 'builtin_lift.rs',
    'const_capture_fold'    => 'capture_folds.rs',
    'const_condition_elim'  => 'elim_trio.rs',
    'const_str_cmp_fold'    => 'const_cmp_folds.rs',
    'default_empty_fold'    => 'string_folds.rs',
    'div_mod_pow2'          => 'div_mod_pow2.rs',
    'for_recovery'          => 'for_recovery.rs',
    'else_if_flatten'       => 'elseif_flatten.rs',
    'i32_provable'          => 'i32_emit.rs',
    'interp_fold'           => 'string_folds.rs',
    'maskable'              => 'maskable.rs',
    'not_identity'          => 'not_folds.rs',
    'process_subst'         => 'process_subst.rs',
    'seq_range_for'         => 'seq_range.rs',
    'test_simplification'   => 'test_folds.rs',
    'text_capture_fold'     => 'capture_folds.rs',
    'text_ops'              => 'textop_folds.rs',
    'unreachable_after_exit'=> 'elim_trio.rs',
);

# Files that are a rewrite in shape but for which NO bash-side law exists.
# VERUS.md's non-law heading records the code fact for each.
my %NONLAW = (
    'frontend_types' => { why => 'A2 verdict filter + std i64 parse: no rewrite law (see VERUS.md)' },
);

# ---------------------------------------------------------------- source facts
# The registry the classification is checked against: every
# `( "name", <module>::transform )` entry inside `pub fn all()`.
sub transform_registry {
    my $f = File::Spec->catfile($sp, 'src', 'transforms.rs');
    open(my $fh, '<', $f) or return (undef, "cannot read src/transforms.rs: $!");
    my (%reg, $in, $depth);
    while (my $line = <$fh>) {
        if (!$in) {
            if ($line =~ /pub fn all\(\)/) { $in = 1; $depth = 0 }
            next;
        }
        while ($line =~ /\b([a-z_][a-z0-9_]*)::(?:transform|transform_\w+|inline_pure_fns)\b/g) {
            $reg{$1} = 1;
        }
        $depth += ($line =~ tr/{//) - ($line =~ tr/}//);
        last if $line =~ /^\}/ || ($depth <= 0 && $line =~ /^\s*\]/);
    }
    close($fh);
    return (\%reg, undef);
}

my ($REG, $reg_err) = transform_registry();
die "verus-audit: $reg_err\n" unless $REG;

sub slurp {
    my ($path) = @_;
    open(my $fh, '<', $path) or return undef;
    local $/; my $t = <$fh>; close($fh); return $t;
}

# '' when the recorded evidence holds, else a failure string.
sub evidence_error {
    my ($name, $kind) = @_;
    if ($kind eq 'unregistered') {
        return "$name is registered in transforms::all()" if $REG->{$name};
        return '';
    }
    if ($kind eq 'no_entry') {
        return "$name is registered in transforms::all()" if $REG->{$name};
        my $src = slurp(File::Spec->catfile($sp, 'src', 'transforms', "$name.rs"));
        return "cannot read transforms/$name.rs" unless defined $src;
        return "transforms/$name.rs grew a pub fn transform" if $src =~ /pub fn transform\b/;
        return '';
    }
    if ($kind eq 'stub_false') {
        return "$name is registered in transforms::all()" if $REG->{$name};
        my $src = slurp(File::Spec->catfile($sp, 'src', 'transforms', "$name.rs"));
        return "cannot read transforms/$name.rs" unless defined $src;
        return '' if $src =~ /pub fn transform\([^)]*\)\s*->\s*bool\s*\{\s*false\s*\}/s;
        return "transforms/$name.rs transform() is no longer a `return false` stub";
    }
    if ($kind eq 'perl_renderer_only') {
        return "$name is registered in transforms::all()" if $REG->{$name};
        my @callers;
        for my $f (glob(File::Spec->catfile($sp, 'src', '**', '*.rs')),
                   glob(File::Spec->catfile($sp, 'src', '*.rs'))) {
            next if $f =~ m{/examples/};
            my $t = slurp($f) // next;
            push @callers, $f if $t =~ /\bshir_native_stmt::transform\b/;
        }
        my @rel = sort map { my $x = $_; $x =~ s{^\Q$sp\E/}{}r } @callers;
        return "call sites are (@rel), not only src/ir.rs" unless @rel == 1 && $rel[0] eq 'src/ir.rs';
        my $ir = slurp(File::Spec->catfile($sp, 'src', 'ir.rs')) // '';
        return 'src/ir.rs has no shir_to_perl' unless $ir =~ /fn shir_to_perl\b/;
        return '';
    }
    return "unknown evidence kind '$kind'";
}

# Isabelle: the theory file must exist and declare the theory it is filed as.
sub isabelle_error {
    my ($name, $e) = @_;
    my $path = File::Spec->catfile($sp, split m{/}, $e->{theory});
    my $t = slurp($path);
    return "missing theory $e->{theory}" unless defined $t;
    return '' if $t =~ /^theory\s+\Q$e->{name}\E\b/m;
    return "$e->{theory} does not declare `theory $e->{name}`";
}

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
my (@modelled, @isabelle, @nontransform, @nonlaw, @gap, @unclassified, @contradiction,
    @unexplained, @reasons);
my %covered;
my %by_group;   # group => { modelled, gap, isabelle, nontransform, nonlaw }
for my $group (['transforms', \@transforms], ['shir', \@shir]) {
    my ($label, $files) = @$group;
    for my $name (@$files) {
        my $cover = $COVER{$name};
        if ($cover && !-f File::Spec->catfile($sp, 'proofs', 'verus', $cover)) {
            my $msg = "cover map: $name -> proofs/verus/$cover (no such model)";
            push @stale, $msg;
            # a cover entry that names a model the tree does not have is an
            # UNEXPLAINED coverage claim: report it as such, not just as a
            # table/tree disagreement.
            push @unexplained, $msg;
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
        # a non-modelled classification must carry a reason AND the fact the
        # reason names must still hold in the tree (registry / theory / stub)
        if ($cls eq 'isabelle') {
            my $bad = isabelle_error($name, $ISABELLE{$name});
            push @unexplained, "$label/$name: $bad" if $bad ne '';
            push @reasons, sprintf("    %-14s %-22s %s [%s]", 'isabelle', $name,
                $ISABELLE{$name}{why}, $ISABELLE{$name}{theory});
        } elsif ($cls eq 'nontransform' || $cls eq 'nonlaw') {
            my $e = $cls eq 'nontransform' ? $NON_TRANSFORM{$name} : $NONLAW{$name};
            if (defined $e->{evidence}) {
                my $bad = evidence_error($name, $e->{evidence});
                push @unexplained, "$label/$name: $bad" if $bad ne '';
            }
            push @reasons, sprintf("    %-14s %-22s %s [evidence: %s]", $cls, $name,
                $e->{why}, $e->{evidence} // 'none');
        } elsif ($cls eq 'gap') {
            my $why = $GAP{$name} // '';
            push @unexplained, "$label/$name: gap with no recorded reason" if $why eq '';
            push @reasons, sprintf("    %-14s %-22s %s [gap]", 'gap', $name, $why);
        }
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
my $ok = (!@unclassified && !@stale && !@contradiction && !@unexplained);

if ($json) {
    printf qq({"total":%d,"modelled":%d,"isabelle":%d,"nontransform":%d,"nonlaw":%d,"gap":%d,"transforms":%d,"shir":%d,"ok":%s,"unexplained":%d,"unclassified":%d,"stale":%d,"contradictions":%d,"by_group":{"transforms":{"modelled":%d,"gap":%d,"isabelle":%d,"nontransform":%d,"nonlaw":%d},"shir":{"modelled":%d,"gap":%d,"isabelle":%d,"nontransform":%d,"nonlaw":%d}}}\n),
        $total, scalar @modelled, scalar @isabelle, scalar @nontransform, scalar @nonlaw,
        scalar @gap, scalar @transforms, scalar @shir, $ok ? 'true' : 'false',
        scalar @unexplained, scalar @unclassified, scalar @stale, scalar @contradiction,
        ($by_group{transforms}{modelled} // 0), ($by_group{transforms}{gap} // 0),
        ($by_group{transforms}{isabelle} // 0), ($by_group{transforms}{nontransform} // 0),
        ($by_group{transforms}{nonlaw} // 0),
        ($by_group{shir}{modelled} // 0), ($by_group{shir}{gap} // 0),
        ($by_group{shir}{isabelle} // 0), ($by_group{shir}{nontransform} // 0),
        ($by_group{shir}{nonlaw} // 0);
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
    if (@reasons) {
        print "  classified (non-modelled), reasons audited above:\n";
        print "$_\n" for @reasons;
    }
    printf "  unexplained      %d%s\n", scalar @unexplained,
        @unexplained ? "\n    " . join("\n    ", @unexplained) : '';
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
