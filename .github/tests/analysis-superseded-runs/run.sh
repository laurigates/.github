#!/usr/bin/env bash
# Pins the cost controls on the three Claude
# analysis workflows that run on every pull request push:
# reusable-quality-code-smell, reusable-a11y-aria and reusable-a11y-wcag.
#
# For each one the shipped YAML must have:
#   - a workflow-level concurrency group that starts with the workflow's own
#     file name (a called workflow's github.workflow is the caller's, and one
#     caller may call several of these, so a shared name would let one cancel
#     another) and keys on the pull request number;
#   - cancel-in-progress only for pull_request events, so a dispatch or
#     schedule run in progress is never cancelled (a queued one can still be
#     replaced by a newer run in the same group);
#   - a job-level `if:` on `analyze` that skips draft pull requests: the
#     draft clause, parenthesised, as its first `&&` operand (the bot gate
#     after it is checked by claude-job-gates).
#
# Workflow-level concurrency group names must also be unique across every
# reusable-*.yml. Job-level groups are not compared.
#
# Usage: .github/tests/analysis-superseded-runs/run.sh   (no arguments)
# Requires: yq (mikefarah v4).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

command -v yq >/dev/null || { echo "FAIL: yq not found on PATH" >&2; exit 1; }

n=0
failures=0
fail() { printf '  FAIL [%s] %s\n' "$1" "$2"; failures=$((failures + 1)); }

want_cancel="\${{ github.event_name == 'pull_request' }}"
want_if="github.event_name != 'pull_request' || github.event.pull_request.draft != true"

for name in reusable-quality-code-smell reusable-a11y-aria reusable-a11y-wcag; do
  f=".github/workflows/$name.yml"
  [ -f "$f" ] || { fail "$name" "$f does not exist"; continue; }

  group="$(yq '.concurrency.group // ""' "$f")"
  n=$((n + 1))
  case "$group" in
    "$name-"*) ;;
    *) fail "$name" "concurrency.group '$group' does not start with '$name-'" ;;
  esac
  n=$((n + 1))
  case "$group" in
    *github.event.pull_request.number*) ;;
    *) fail "$name" "concurrency.group '$group' does not key on github.event.pull_request.number" ;;
  esac

  cancel="$(yq '.concurrency.cancel-in-progress // ""' "$f")"
  n=$((n + 1))
  [ "$cancel" = "$want_cancel" ] || fail "$name" "cancel-in-progress is '$cancel', expected '$want_cancel'"

  job_if="$(yq '.jobs.analyze.if // ""' "$f")"
  n=$((n + 1))
  case "$job_if" in
    "($want_if) && "*) ;;
    *) fail "$name" "jobs.analyze.if is '$job_if', expected it to start with '($want_if) && '" ;;
  esac
done

# Workflow-level group names across every reusable workflow must not collide.
shopt -s nullglob
groups=()
for f in .github/workflows/reusable-*.yml .github/workflows/reusable-*.yaml; do
  g="$(yq '.concurrency.group // ""' "$f")"
  [ -n "$g" ] && groups+=("$g")
done
shopt -u nullglob
n=$((n + 1))
[ "${#groups[@]}" -ge 3 ] || fail "scan" "found ${#groups[@]} concurrency groups, expected at least 3"
dupes="$(printf '%s\n' "${groups[@]}" | sort | uniq -d)"
n=$((n + 1))
[ -z "$dupes" ] || fail "scan" "duplicate concurrency groups: $dupes"

if [ "$failures" -gt 0 ]; then
  echo "FAIL: analysis-superseded-runs ($failures of $n assertion(s) failed)"
  exit 1
fi
echo "PASS: analysis-superseded-runs ($n assertion(s))"
