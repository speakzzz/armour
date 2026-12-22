#!/bin/sh
# ------------------------------------------------------------------------------------------------
# Armour: run every tcltest suite in this directory.
#
# Each suite prints one summary line of the form
#   <name>.test:  Total N  Passed N  Skipped N  Failed N
# This collects them, totals the columns, and exits non-zero if anything failed or if a suite
# could not run at all -- so it is usable as a pre-commit or CI check.
#
#   Usage:  ./tests/run.sh            (from the armour directory, or from tests/)
#           ./tests/run.sh -q         quiet: totals only
# ------------------------------------------------------------------------------------------------

set -u

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
quiet=0
[ "${1:-}" = "-q" ] && quiet=1

if ! command -v tclsh >/dev/null 2>&1; then
    echo "error: tclsh not found -- install tcl (apt install tcl)" >&2
    exit 2
fi
if [ ! -f "$here/../armour.tcl" ]; then
    echo "error: ../armour.tcl not found relative to $here" >&2
    echo "       run this from the armour directory, with the suites in tests/" >&2
    exit 2
fi

tot=0; pass=0; skip=0; fail=0; suites=0; broken=0

for t in "$here"/*.test; do
    [ -e "$t" ] || { echo "no .test files in $here" >&2; exit 2; }
    name=$(basename "$t")
    out=$(cd "$here/.." && tclsh "tests/$name" 2>&1)
    line=$(printf '%s\n' "$out" | grep -E "^[A-Za-z0-9_]+\.test:" | tail -1)

    if [ -z "$line" ]; then
        # -- the suite produced no summary: it died before cleanupTests
        broken=$((broken + 1)); suites=$((suites + 1))
        echo "$name: DID NOT COMPLETE"
        printf '%s\n' "$out" | tail -5 | sed 's/^/    /'
        continue
    fi

    n=$(printf '%s\n' "$line" | sed -n 's/.*Total[^0-9]*\([0-9]*\).*/\1/p')
    p=$(printf '%s\n' "$line" | sed -n 's/.*Passed[^0-9]*\([0-9]*\).*/\1/p')
    s=$(printf '%s\n' "$line" | sed -n 's/.*Skipped[^0-9]*\([0-9]*\).*/\1/p')
    f=$(printf '%s\n' "$line" | sed -n 's/.*Failed[^0-9]*\([0-9]*\).*/\1/p')

    tot=$((tot + ${n:-0})); pass=$((pass + ${p:-0}))
    skip=$((skip + ${s:-0})); fail=$((fail + ${f:-0}))
    suites=$((suites + 1))

    [ "$quiet" -eq 1 ] || printf '%-20s total %4s  passed %4s  skipped %3s  failed %3s\n' \
        "$name" "${n:-?}" "${p:-?}" "${s:-?}" "${f:-?}"

    # -- name the failing cases, so the summary is actionable on its own
    if [ "${f:-0}" -gt 0 ]; then
        printf '%s\n' "$out" | grep -E "^==== .* FAILED$" | sed 's/^==== /    FAILED: /; s/ FAILED$//'
    fi
done

echo "-----"
echo "$suites suites: $tot tests, $pass passed, $skip skipped, $fail failed"

if [ "$broken" -gt 0 ]; then
    echo "$broken suite(s) did not complete"
    exit 2
fi
[ "$fail" -eq 0 ] || exit 1
exit 0
