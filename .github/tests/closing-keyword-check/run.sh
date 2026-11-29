#!/usr/bin/env bash
# The single-quoted ${{ }} strings below are literal workflow expressions.
# shellcheck disable=SC2016
#
# Regression test for .github/actions/closing-keyword-check: the script that
# rejects GitHub closing keywords (close/fix/resolve and their -s/-d forms)
# followed by an issue reference in a commit message, the pre-commit hook that
# publishes it (.pre-commit-hooks.yaml), and the opt-in closing-keyword-check
# job of reusable-enforce-conventional-commits.yml.
#
# GitHub closes an issue when a commit carrying such a keyword lands on the
# default branch. With squash_merge_commit_message = COMMIT_MESSAGES the branch
# commits' messages become the squash body, so a closing keyword in any of them
# closes the issue whatever the PR body says (laurigates/claude-plugins#3801).
#
# This test:
#   - runs check.sh against fixture messages, rejected and allowed;
#   - checks the hook entry points at check.sh and runs at commit-msg;
#   - runs the action's shipped step against a stub gh listing PR commits;
#   - checks the job wiring: mode validation, fully qualified uses:, no ${{ in
#     a run body, default off.
#
# WORKFLOW / ACTION_DIR override the files under test.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

NAME="closing-keyword-check"
WORKFLOW=${WORKFLOW:-.github/workflows/reusable-enforce-conventional-commits.yml}
ACTION_DIR=${ACTION_DIR:-.github/actions/closing-keyword-check}
JOB="closing-keyword-check"
VALIDATE_STEP="Validate closing-keyword-check"
CHECK_STEP="Check PR commit messages for closing keywords"
SENTINEL=STUB-GH-c10e5e

fatal() { printf 'FAIL: %s: %b\n' "$NAME" "$*"; exit 1; }
command -v yq >/dev/null || fatal "yq is required"
command -v jq >/dev/null || fatal "jq is required"

CHECK="$ACTION_DIR/check.sh"
ACTION="$ACTION_DIR/action.yml"
[ -f "$CHECK" ] || fatal "$CHECK not found"
[ -x "$CHECK" ] || fatal "$CHECK is not executable (pre-commit language: script runs it directly)"
[ -f "$ACTION" ] || fatal "$ACTION not found"
[ -f "$WORKFLOW" ] || fatal "$WORKFLOW not found"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
n=0

# --- check.sh against fixture messages -------------------------------------

msg() { printf '%b' "$2" >"$work/$1"; }

expect() { # expect <rc> <fixture> [<substring of output>]
  local want=$1 f=$2 needle=${3:-} out rc=0
  out=$("$CHECK" "$work/$f" 2>&1) || rc=$?
  [ "$rc" = "$want" ] || fatal "$f: exit $rc, want $want. Output:\n$out"
  if [ -n "$needle" ]; then
    grep -Fq -- "$needle" <<<"$out" || fatal "$f: output lacks '$needle':\n$out"
  fi
  n=$((n + 1))
}

# Rejected: every keyword form GitHub reads, each reference form.
for kw in close closes closed fix fixes fixed resolve resolves resolved Fixes FIXES Closes Resolved; do
  msg "kw-$kw" "fix: thing\n\n$kw #12\n"
  expect 1 "kw-$kw" ":3:"
done
msg colon "fix: thing\n\nFixes: #12\n";                        expect 1 colon "Fixes: #12"
msg nospace "fix: thing\n\nFixes#12\n";                       expect 1 nospace "Fixes#12"
msg cross "fix: thing\n\nFixes laurigates/claude-plugins#3801\n"; expect 1 cross "laurigates/claude-plugins#3801"
msg url "fix: thing\n\nCloses https://github.com/laurigates/dotfiles/issues/7\n"; expect 1 url "issues/7"
msg gh "fix: thing\n\nresolves GH-9\n";                        expect 1 gh "GH-9"
msg subject "fix: handle empty input, fixes #4\n";             expect 1 subject ":1:"
msg midline "fix: thing\n\nThis change fixes #5 for good.\n";  expect 1 midline "fixes #5"
msg paren "fix: thing\n\n(closes #6)\n";                        expect 1 paren "closes #6"
msg multi "fix: thing\n\nFixes #1\nRefs #2\nCloses #3\n";      expect 1 multi ":5:"

# Allowed.
msg refs "fix: thing\n\nRefs #1\n";                            expect 0 refs
msg prose "fix: thing\n\nThis fixes the parser on empty input.\n"; expect 0 prose
msg prose-later "fix: thing\n\nFixed in a later step; see #3 for context.\n"; expect 0 prose-later
msg wordpart "fix: thing\n\nprefixes #3 and suffixes #4 are kept\n"; expect 0 wordpart
msg wordpart-nospace "fix: thing\n\nbranch hotfix#3 and prefix#4\n"; expect 0 wordpart-nospace
msg nonum "fix: thing\n\nCloses the gap\n";                    expect 0 nonum
msg comment "fix: thing\n\n# Fixes #1 (a git template comment)\n"; expect 0 comment
msg scissors "fix: thing\n\n# ------------------------ >8 ------------------------\ndiff\n+Fixes #1\n"; expect 0 scissors
msg empty "";                                                  expect 0 empty

# Several files: one bad file fails the run and is named.
expect_multi() {
  local out rc=0
  out=$("$CHECK" "$work/refs" "$work/cross" 2>&1) || rc=$?
  [ "$rc" = 1 ] || fatal "two files, one bad: exit $rc, want 1"
  grep -Fq "$work/cross:3:" <<<"$out" || fatal "two files: bad file not named:\n$out"
  n=$((n + 1))
}
expect_multi

rc=0; "$CHECK" >/dev/null 2>&1 || rc=$?
[ "$rc" = 2 ] || fatal "no arguments: exit $rc, want 2 (usage error)"
n=$((n + 1))

# --- pre-commit hook definition --------------------------------------------

HOOKS=.pre-commit-hooks.yaml
[ -f "$HOOKS" ] || fatal "$HOOKS not found"
hook=$(yq -o=json ".[] | select(.id == \"no-closing-keywords\")" "$HOOKS")
[ -n "$hook" ] || fatal "$HOOKS has no no-closing-keywords hook"
[ "$(jq -r .entry <<<"$hook")" = "$CHECK" ] || fatal "hook entry is not $CHECK"
[ "$(jq -r .language <<<"$hook")" = script ] || fatal "hook language is not script"
[ "$(jq -c .stages <<<"$hook")" = '["commit-msg"]' ] || fatal "hook stages is not [commit-msg]"
n=$((n + 4))

# --- the action's shipped step against a stub gh ---------------------------

step=$(yq -r '.runs.steps[] | select(.name == "'"$CHECK_STEP"'") | .run' "$ACTION")
[ -n "$step" ] || fatal "$ACTION has no step '$CHECK_STEP'"
grep -Fq '${{' <<<"$step" && fatal "action step body contains \${{ (pass inputs through env)"
n=$((n + 1))

mkdir -p "$work/bin"
cat >"$work/bin/gh" <<EOF
#!/usr/bin/env bash
echo "$SENTINEL \$*" >>"$work/gh.log"
cat "$work/commits.json"
EOF
chmod +x "$work/bin/gh"
[ "$(PATH="$work/bin:$PATH" command -v gh)" = "$work/bin/gh" ] || fatal "stub gh not first on PATH"

run_step() { # run_step <mode> -> sets rc, out
  rc=0
  out=$(cd "$work" && PATH="$work/bin:$PATH" GITHUB_ACTION_PATH="$OLDPWD/$ACTION_DIR" \
    GH_TOKEN=x REPO=o/r PR_NUMBER=7 MODE="$1" bash -c "$step" 2>&1) || rc=$?
}

# gh api --paginate --jq emits one JSON object per commit.
printf '%s\n' \
  '{"sha":"aaaaaaa1111","message":"feat: one\n\nRefs #1"}' \
  '{"sha":"bbbbbbb2222","message":"fix: two\n\nFixes #3801"}' >"$work/commits.json"
: >"$work/gh.log"
run_step error
grep -Fq "$SENTINEL" "$work/gh.log" || fatal "stub gh was not called"
grep -Fq "repos/o/r/pulls/7/commits" "$work/gh.log" || fatal "step did not list the PR's commits"
[ "$rc" = 1 ] || fatal "mode error, bad commit: exit $rc, want 1:\n$out"
grep -Fq "::error" <<<"$out" || fatal "mode error: no ::error annotation:\n$out"
grep -Fq "bbbbbbb" <<<"$out" || fatal "offending commit not named:\n$out"
grep -Fq "aaaaaaa" <<<"$out" && fatal "clean commit reported:\n$out"
n=$((n + 6))

run_step warn
[ "$rc" = 0 ] || fatal "mode warn, bad commit: exit $rc, want 0:\n$out"
grep -Fq "::warning" <<<"$out" || fatal "mode warn: no ::warning annotation:\n$out"
n=$((n + 2))

printf '%s\n' '{"sha":"ccccccc3333","message":"docs: x\n\nRefs #1"}' >"$work/commits.json"
run_step error
[ "$rc" = 0 ] || fatal "clean commits: exit $rc, want 0:\n$out"
n=$((n + 1))

# --- workflow wiring -------------------------------------------------------

default=$(yq -r '.on.workflow_call.inputs."closing-keyword-check".default' "$WORKFLOW")
[ "$default" = off ] || fatal "closing-keyword-check input default is '$default', want off"
jif=$(yq -r ".jobs.\"$JOB\".if" "$WORKFLOW")
grep -Fq "inputs.closing-keyword-check != 'off'" <<<"$jif" || fatal "job if: does not gate on the input"
uses=$(yq -r ".jobs.\"$JOB\".steps[].uses | select(. != null)" "$WORKFLOW")
[ "$uses" = "laurigates/.github/.github/actions/closing-keyword-check@main" ] \
  || fatal "job does not use the action fully qualified at @main (got '$uses')"
runs=$(yq -r ".jobs.\"$JOB\".steps[].run | select(. != null)" "$WORKFLOW")
grep -Fq '${{' <<<"$runs" && fatal "a run body in $JOB contains \${{"
n=$((n + 4))

validate=$(yq -r ".jobs.\"$JOB\".steps[] | select(.name == \"$VALIDATE_STEP\") | .run" "$WORKFLOW")
[ -n "$validate" ] || fatal "job has no step '$VALIDATE_STEP'"
for m in warn error; do
  MODE=$m bash -c "$validate" >/dev/null 2>&1 || fatal "validate rejects '$m'"
done
for m in true block ''; do
  MODE=$m bash -c "$validate" >/dev/null 2>&1 && fatal "validate accepts '$m'"
done
n=$((n + 5))

echo "PASS: $NAME ($n assertion(s))"
