#!/usr/bin/env bash
# Every job of a reusable workflow takes its runner from the caller's
# SELF_HOSTED_RUNNER repository variable, with a GitHub-hosted fallback, so a
# private repo can move to its own runner without a change here. The workflows
# in HOSTED_ONLY cannot run on a runner without Docker, or publish with a
# GitHub-hosted-only identity, and must not read the variable.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

HOSTED_ONLY=' reusable-container-build reusable-container-release reusable-npm-publish reusable-renovate '
SWITCH="^\\$\\{\\{ vars\\.SELF_HOSTED_RUNNER \\|\\| ('ubuntu-(slim|latest)'|inputs\\.runner) \\}\\}$"

shopt -s nullglob
n=0
failures=0
exempt=0
for wf in .github/workflows/reusable-*.yml .github/workflows/reusable-*.yaml; do
  name=$(basename "${wf%.*}")
  while IFS=$'\t' read -r job runner; do
    [ -n "$job" ] || continue
    n=$((n + 1))
    if [[ $HOSTED_ONLY == *" $name "* ]]; then
      exempt=$((exempt + 1))
      if [[ $runner == *SELF_HOSTED_RUNNER* ]]; then
        echo "FAIL: $wf job $job must stay GitHub-hosted, runs-on is $runner"
        failures=$((failures + 1))
      fi
    elif ! [[ $runner =~ $SWITCH ]]; then
      echo "FAIL: $wf job $job ignores SELF_HOSTED_RUNNER, runs-on is $runner"
      failures=$((failures + 1))
    fi
  done < <(yq -r '.jobs | to_entries | .[] | select(.value | has("runs-on")) | [.key, .value.runs-on] | @tsv' "$wf")
done

[ "$n" -gt "$exempt" ] && [ "$exempt" -gt 0 ] || { echo "FAIL: scanned $n job(s), $exempt exempt"; exit 1; }
[ "$failures" -eq 0 ] || exit 1
echo "PASS: runner-choice ($n assertion(s))"
