#!/usr/bin/env bash
# Regression test for laurigates/.github#220: the Claude review and analysis
# workflows skip bot and listed-author runs in the job `if:` (no runner, no
# billed minute) without ever skipping a run their in-job gate step would let
# through. check.py evaluates each shipped job `if:` with gh_expr.py and runs
# the shipped step body over the same matrix; see its docstring.
#
# Usage: bash .github/tests/claude-job-gates/run.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
command -v yq >/dev/null || { echo "FATAL: yq (mikefarah) is required" >&2; exit 1; }
exec python3 -I -B .github/tests/claude-job-gates/check.py
