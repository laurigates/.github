#!/usr/bin/env bash
# Regression test for #191: reusable-release-please.yml's untagged-release step
# reports a merged release PR that release-please left `autorelease: pending`.
#
# Extracts the shipped `if:` and `run:` of the step with id `untagged-release`
# and runs the body against a stub `gh` that replays a `gh pr list` answer.
#
# Needs: bash, yq v4 (mikefarah), jq, git. No arguments.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

NAME=release-please-untagged
WF=${1:-.github/workflows/reusable-release-please.yml}
ASSERTIONS=0

fail() {
  echo "FAIL: ${NAME}: $*" >&2
  exit 1
}
pass() { ASSERTIONS=$((ASSERTIONS + 1)); }
expect_eq() { # description, expected, actual
  [ "$2" = "$3" ] || fail "$1: expected [$2], got [$3]"
  pass
}
expect_contains() { # description, needle, haystack
  grep -Fq -- "$2" <<<"$3" || fail "$1: [$2] not in output: $3"
  pass
}

command -v yq >/dev/null 2>&1 || fail "yq (mikefarah v4) is not on PATH"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

STEP='.jobs.release-please.steps[] | select(.id == "untagged-release")'
yq "$STEP | .run" "$WF" >"$TMP/body.sh"
[ -s "$TMP/body.sh" ] || fail "no run: body for step id untagged-release in $WF"
pass

COND=$(yq "$STEP | .if" "$WF")
expect_contains "runs only on push" "github.event_name == 'push'" "$COND"
expect_contains "honours missed-release-check: off" "inputs.missed-release-check != 'off'" "$COND"
expect_contains "skipped when a release was created" "steps.release.outputs.releases_created != 'true'" "$COND"

# The step must sit before the releasable-commit guard, so an `error` there
# cannot skip it.
ORDER=$(yq '[.jobs.release-please.steps[].id] | join(" ")' "$WF")
case "$ORDER" in
  *untagged-release*missed-release*) pass ;;
  *) fail "untagged-release must come before missed-release (got: $ORDER)" ;;
esac

# Stub gh: prints a sentinel, records its arguments, replays $GH_REPLY.
mkdir -p "$TMP/bin"
cat >"$TMP/bin/gh" <<'SH'
#!/usr/bin/env bash
echo "STUB-GH-SENTINEL" >&2
printf '%s\n' "$*" >"$GH_ARGS_FILE"
[ "${GH_FAIL:-}" = 1 ] && exit 1
printf '%s' "$GH_REPLY"
SH
chmod +x "$TMP/bin/gh"
[ "$(PATH="$TMP/bin:$PATH" command -v gh)" = "$TMP/bin/gh" ] || fail "stub gh is not first on PATH"
pass

run_step() { # mode, reply, [gh_fail] -> sets RC, OUT, OUTPUTS, SUMMARY
  : >"$TMP/out" && : >"$TMP/summary"
  set +e
  OUT=$(PATH="$TMP/bin:$PATH" GH_ARGS_FILE="$TMP/args" GH_REPLY="$2" GH_FAIL="${3:-}" \
    REPO=o/r BRANCH=main MODE="$1" GITHUB_OUTPUT="$TMP/out" GITHUB_STEP_SUMMARY="$TMP/summary" \
    bash "$TMP/body.sh" 2>&1)
  RC=$?
  set -e
  OUTPUTS=$(cat "$TMP/out")
  SUMMARY=$(cat "$TMP/summary")
}

PENDING='[{"number":18,"title":"chore: release main","mergedAt":"2026-11-24T10:00:00Z"}]'

run_step warn '[]'
expect_contains "stub gh ran" "STUB-GH-SENTINEL" "$OUT"
expect_eq "nothing pending: exit 0" 0 "$RC"
expect_eq "nothing pending: output false" "untagged_release=false" "$OUTPUTS"
ARGS=$(cat "$TMP/args")
expect_contains "lists merged PRs" "--state merged" "$ARGS"
expect_contains "on the pushed branch" "--base main" "$ARGS"
expect_contains "with the pending label" "--label autorelease: pending" "$ARGS"

run_step warn "$PENDING"
expect_eq "pending in warn mode: exit 0" 0 "$RC"
expect_eq "pending: output true" "untagged_release=true" "$OUTPUTS"
expect_contains "warn mode annotates" "::warning::release-please did not tag 1 merged release PR(s)" "$OUT"
expect_contains "summary names the PR" "- #18 chore: release main" "$SUMMARY"

run_step error "$PENDING"
expect_eq "pending in error mode: exit 1" 1 "$RC"
expect_contains "error mode annotates" "::error::release-please did not tag 1 merged release PR(s)" "$OUT"

run_step warn '' 1
expect_eq "gh failure: exit 0" 0 "$RC"
expect_contains "gh failure: notice" "::notice::Could not list merged release PRs" "$OUT"
expect_eq "gh failure: no output" "" "$OUTPUTS"

run_step bogus '[]'
expect_eq "invalid mode: exit 1" 1 "$RC"
expect_contains "invalid mode: error" "missed-release-check must be one of warn, error, off" "$OUT"

echo "PASS: ${NAME} (${ASSERTIONS} assertion(s))"
