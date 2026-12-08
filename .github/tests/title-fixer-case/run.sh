#!/usr/bin/env bash
# Regression test: when reusable-enforce-conventional-commits.yml infers
# the type from a leading verb, it must not lowercase an acronym that starts
# the subject ("Add API ..." became "feat: aPI ...").
#
# EXTRACTS the shipped github-script body of the fix-pr-title job and runs it
# in node with a stub context/github/core, then asserts the title it sends to
# pulls.update.
#
# Usage: bash .github/tests/title-fixer-case/run.sh   (or: just test title-fixer-case)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

NAME=title-fixer-case
WF=.github/workflows/reusable-enforce-conventional-commits.yml
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

command -v yq >/dev/null || { echo "FATAL: yq (mikefarah) is required" >&2; exit 1; }
command -v node >/dev/null || { echo "FATAL: node is required" >&2; exit 1; }

yq '.jobs.fix-pr-title.steps[] | select(.uses // "" | test("^actions/github-script@")) | .with.script' "$WF" > "$work/script.js"
[ -s "$work/script.js" ] && grep -Fq 'function attemptFix' "$work/script.js" \
  || { echo "FATAL: could not extract the fix-pr-title script from $WF" >&2; exit 1; }

cat > "$work/harness.js" <<'JS'
const fs = require('fs');
const body = fs.readFileSync(process.argv[2], 'utf8');
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const run = new AsyncFunction('context', 'github', 'core', body);
const cases = [
  // [input title, expected title sent to pulls.update, or null for no update]
  ['Add API gateway module (ADR-0024)', 'feat: API gateway module (ADR-0024)'],
  ['Add GKE autopilot cluster', 'feat: GKE autopilot cluster'],
  ['Add ADR-0024 for clusters', 'feat: ADR-0024 for clusters'],
  ['Fix CI cache key', 'fix: CI cache key'],
  ['Add OAuth2 support', 'feat: OAuth2 support'],
  ['Add Feature X', 'feat: feature X'],
  ['Fixed Broken link in docs', 'fix: broken link in docs'],
  ['Add A new thing', 'feat: a new thing'],
  ['Update Docs, again', 'chore: docs, again'],
  ['Add Read-only mode', 'feat: read-only mode'],
  ["Fix User's settings page", "fix: user's settings page"],
  ['Add Ääni support', 'feat: ääni support'],
  ['Add Read-Only mode', 'feat: Read-Only mode'],
  ['feat: already fine', null],
];
(async () => {
  let failures = 0;
  for (const [title, want] of cases) {
    let sent = null;
    const context = { payload: { pull_request: { title, number: 1 } }, repo: { owner: 'o', repo: 'r' } };
    const github = { rest: { pulls: { update: async (args) => { sent = args.title; } } } };
    const core = { warning: () => {}, setFailed: (m) => { sent = `FAILED: ${m.split('\n')[0]}`; } };
    const log = console.log; console.log = () => {};
    try { await run(context, github, core); } finally { console.log = log; }
    if (sent !== want) {
      console.log(`  FAIL [${title}] expected ${JSON.stringify(want)}, got ${JSON.stringify(sent)}`);
      failures++;
    }
  }
  console.log(`RESULT ${cases.length} ${failures}`);
})();
JS

out="$(EXTRA_ALIASES='' node "$work/harness.js" "$work/script.js")"
printf '%s\n' "$out" | grep -v '^RESULT' || true
read -r _ total failed <<<"$(grep '^RESULT' <<<"$out")"
[ -n "${total:-}" ] || { echo "FAIL: $NAME (harness printed no result)"; exit 1; }
if [ "$failed" != "0" ]; then
  echo "FAIL: $NAME ($failed of $total case(s) failed)"
  exit 1
fi
echo "PASS: $NAME ($total assertion(s))"
