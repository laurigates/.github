#!/usr/bin/env bash
# Regression test for .github/actions/script-to-issue/rolling.sh: the open
# report of a rolling audit is commented on while findings remain and closed
# once a run is clean.
#
#   A  findings: comments on the newest matched issue, closes nothing
#   B  clean: closes every matched issue, comments the run URL
#   C  a missing body file is an error, not a clean run
#   D  a gh failure exits 1 and the other issues are still closed
#   E  usage errors exit 2 and call gh for nothing
#   F  the composite runs the audit and rolling.sh while a report is open
#
# A stub `gh` on PATH records every call.
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/../../.." && pwd)"
action_dir="${ACTION_DIR:-$repo_root/.github/actions/script-to-issue}"

tmp="$(mktemp -d)" || { echo "FAIL: mktemp -d failed" >&2; exit 1; }
trap 'rm -rf "$tmp"' EXIT

pass_count=0
fail_count=0
assert() {
  if [ "$2" = "true" ]; then
    pass_count=$((pass_count + 1))
  else
    echo "FAIL: $1" >&2
    fail_count=$((fail_count + 1))
  fi
}
contains() { grep -q -- "$2" <<<"$1" && echo true || echo false; }
lacks() { grep -q -- "$2" <<<"$1" && echo false || echo true; }
is_rc() { [ "$RC" -eq "$1" ] && echo true || echo false; }

mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_STUB_ARGS"
[ "${3:-}" != "${GH_STUB_FAIL_ISSUE:-none}" ]
STUB
chmod +x "$tmp/bin/gh"

echo "drift in x.md" > "$tmp/findings.md"
: > "$tmp/empty.md"
URL=https://example.test/runs/1

run() { # sets OUT, RC, ARGS
  : > "$tmp/args"
  OUT="$(PATH="$tmp/bin:$PATH" GH_STUB_ARGS="$tmp/args" GITHUB_REPOSITORY="o/r" \
    bash "$action_dir/rolling.sh" "$@" 2>&1)"
  RC=$?
  ARGS="$(<"$tmp/args")"
}

run --matched 12,34 --body-file "$tmp/findings.md" --run-url "$URL"
assert "A exits 0" "$(is_rc 0)"
assert "A comments the findings on the newest issue" \
  "$(contains "$ARGS" "^issue comment 34 --repo o/r --body-file $tmp/findings.md\$")"
assert "A makes one call" "$([ "$(wc -l <"$tmp/args")" -eq 1 ] && echo true || echo false)"
assert "A reports COMMENTED=34" "$(contains "$OUT" '^COMMENTED=34$')"

run --matched 12,34 --body-file "$tmp/empty.md" --run-url "$URL"
assert "B exits 0" "$(is_rc 0)"
assert "B closes the first" "$(contains "$ARGS" '^issue close 12 --repo o/r --reason completed')"
assert "B closes the second" "$(contains "$ARGS" '^issue close 34 ')"
assert "B names the run" "$(contains "$ARGS" "$URL")"
assert "B reports CLOSED=12,34" "$(contains "$OUT" '^CLOSED=12,34$')"

run --matched 12 --body-file "$tmp/absent.md" --run-url "$URL"
assert "C a missing body file exits 2" "$(is_rc 2)"
assert "C closes nothing" "$(lacks "$ARGS" 'issue')"

GH_STUB_FAIL_ISSUE=12 run --matched 12,34 --body-file "$tmp/empty.md" --run-url "$URL"
assert "D a failed close exits 1" "$(is_rc 1)"
assert "D reports only the closed one" "$(contains "$OUT" '^CLOSED=34$')"
GH_STUB_FAIL_ISSUE=12 run --matched 12 --body-file "$tmp/findings.md" --run-url "$URL"
assert "D a failed comment exits 1" "$(is_rc 1)"

for bad in "" "12," "x" "12 34"; do
  run --matched "$bad" --body-file "$tmp/empty.md" --run-url "$URL"
  assert "E --matched '$bad' exits 2" "$(is_rc 2)"
  assert "E --matched '$bad' calls no gh" "$(lacks "$ARGS" 'issue')"
done
run --matched 12 --body-file "$tmp/empty.md"
assert "E missing --run-url exits 2" "$(is_rc 2)"
run --matched 12 --bogus
assert "E unknown argument exits 2" "$(is_rc 2)"

action="$action_dir/action.yml"
if ! python3 -c 'import yaml' 2>/dev/null; then
  echo "FAIL: python3 yaml module missing; F asserts nothing without it" >&2
  exit 1
fi
wiring="$(python3 - "$action" <<'PY'
import sys, yaml
steps = {s["name"]: s for s in yaml.safe_load(open(sys.argv[1], encoding="utf-8"))["runs"]["steps"]}
print("RUN", " ".join(steps["Run the audit script"]["if"].split()))
print("ROLL", " ".join(steps["Update the rolling report"]["if"].split()))
print("CREATE", " ".join(steps["Create the issue"]["if"].split()))
print("CALL", steps["Update the rolling report"]["run"].replace("\n", " "))
PY
)"
assert "F the audit also runs while a report is open" \
  "$(contains "$wiring" "^RUN .*exists == 'false' || inputs.rolling == 'true')\$")"
assert "F rolling.sh runs only on an open report" \
  "$(contains "$wiring" "^ROLL inputs.rolling == 'true' && steps.guard.outputs.exists == 'true'\$")"
assert "F a second report is never filed" "$(contains "$wiring" "^CREATE .*exists == 'false'")"
assert "F rolling.sh is called from the action's own directory" \
  "$(contains "$wiring" '^CALL .*"$ACTION_PATH/rolling.sh"')"

echo "PASS=$pass_count FAIL=$fail_count"
[ "$fail_count" -eq 0 ]
