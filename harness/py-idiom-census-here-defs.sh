# ── helper defs by source (M6b): per-helper-name def counts ──────────────
# The census already counts every `def __sh_` line as one total
# (`helperDefs`). To make the M6a `__sh_here` add / `__sh_bash_in` retire swap
# readable from the same inspect run, count the two named defs the same way
# the `bashReentryIn` preamble is counted (one def line per program, body vs
# helper scope), plus a worst-def-file derivation and a budget gate on the
# inspect output. Scope: helper defs as a cost line — no new idiom logic.
HERE_DEF_BODY=$(count_body '^def __sh_here\(')
HERE_DEF_HELPER=$(count_helper '^def __sh_here\(')
HERE_DEFS=$((HERE_DEF_BODY + HERE_DEF_HELPER))
BASH_IN_DEF_BODY=$(count_body '^def __sh_bash_in\(')
BASH_IN_DEF_HELPER=$(count_helper '^def __sh_bash_in\(')
BASH_IN_DEFS=$((BASH_IN_DEF_BODY + BASH_IN_DEF_HELPER))
