#!/usr/bin/env bash
# The container reusables take a `runner` input and an optional smoke test
# (laurigates/.github#220, for laurigates/slimmed#28). Both default to the
# behaviour before them: ubuntu-latest, and no smoke test. When a caller sets
# smoke-test-command, one platform of the image is built into the local
# daemon and the command runs against it BEFORE the step that pushes, so an
# image that does not start is never published.
#
# Checks, in reusable-container-build.yml and reusable-container-release.yml:
# the input defaults; runs-on; that every smoke step is gated on the command
# being set (and, in release, on the rebuild path, the only path that
# builds); that the smoke steps come before the push; that the build loads
# and does not push the tag the run step tests; and runs the extracted run
# body, which must be byte-identical in both files.
#
# Usage: bash .github/tests/container-smoke-hook/run.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

NAME=container-smoke-hook
command -v yq >/dev/null || { echo "FATAL: yq (mikefarah) is required" >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failures=0
checks=0
CASE=init
fail() { printf '  FAIL [%s] %s\n' "$CASE" "$1"; failures=$((failures + 1)); }
eq() { checks=$((checks + 1)); [ "$1" = "$2" ] || fail "$3: got '$1', expected '$2'"; }

GUARD="inputs.smoke-test-command != ''"
REBUILD="(steps.pr-image.outputs.exists != 'true' || steps.freshness.outputs.stale == 'true')"
ref_body=""

for pair in "reusable-container-build.yml:build:Build and push pre-release image" \
            "reusable-container-release.yml:release:Build and push release candidate (PR image missing or stale)"; do
  file="${pair%%:*}"; rest="${pair#*:}"; job="${rest%%:*}"; push_step="${rest#*:}"
  WF=".github/workflows/$file"
  CASE="$file"
  inp() { K="$1" yq '.on.workflow_call.inputs[strenv(K)].default' "$WF"; }
  eq "$(inp runner)" "ubuntu-latest" "runner default"
  eq "$(inp smoke-test-command)" "" "smoke-test-command default"
  eq "$(inp smoke-test-platform)" "linux/arm64" "smoke-test-platform default"
  eq "$(J="$job" yq '.jobs[strenv(J)].runs-on' "$WF")" "\${{ inputs.runner }}" "runs-on"

  steps="[.jobs.$job.steps[]]"
  idx() { N="$1" yq "$steps | to_entries | map(select(.value.name == strenv(N))) | .[0].key // -1" "$WF"; }
  i_qemu="$(idx 'Set up QEMU for the smoke test')"
  i_build="$(idx 'Build the smoke-test image')"
  i_run="$(idx 'Smoke-test the image')"
  i_push="$(idx "$push_step")"
  checks=$((checks + 1))
  if [ "$i_qemu" -ge 0 ] && [ "$i_qemu" -lt "$i_build" ] && [ "$i_build" -lt "$i_run" ] && [ "$i_run" -lt "$i_push" ]; then :; else
    fail "step order must be QEMU < smoke build < smoke run < '$push_step' (got $i_qemu $i_build $i_run $i_push)"
  fi
  # yq reads index -1 as the last step, so stop before checking a missing one.
  if [ "$i_qemu" -lt 0 ] || [ "$i_build" -lt 0 ] || [ "$i_run" -lt 0 ]; then continue; fi

  want_if="$GUARD"
  [ "$job" = release ] && want_if="$GUARD && $REBUILD"
  for i in "$i_qemu" "$i_build" "$i_run"; do
    eq "$(yq "$steps | .[$i].if // \"\"" "$WF")" "$want_if" "if: of step $i"
  done

  eq "$(yq "$steps | .[$i_qemu].uses" "$WF" | cut -d@ -f1)" "docker/setup-qemu-action" "QEMU step action"
  eq "$(yq "$steps | .[$i_build].with.load" "$WF")" "true" "smoke build load"
  eq "$(yq "$steps | .[$i_build].with.push" "$WF")" "false" "smoke build push"
  eq "$(yq "$steps | .[$i_build].with.platforms" "$WF")" "\${{ inputs.smoke-test-platform }}" "smoke build platforms"
  eq "$(yq "$steps | .[$i_build].with.tags" "$WF")" "$(yq "$steps | .[$i_run].env.SMOKE_IMAGE" "$WF")" "smoke build tag vs SMOKE_IMAGE"
  eq "$(yq "$steps | .[$i_run].env.SMOKE_TEST_COMMAND" "$WF")" "\${{ inputs.smoke-test-command }}" "SMOKE_TEST_COMMAND binding"
  eq "$(yq "$steps | .[$i_run].env.SMOKE_PLATFORM" "$WF")" "\${{ inputs.smoke-test-platform }}" "SMOKE_PLATFORM binding"

  body="$work/$job.sh"
  yq "$steps | .[$i_run].run" "$WF" > "$body"
  checks=$((checks + 1))
  if grep -qF '${{' "$body"; then fail "the smoke run body interpolates an expression; pass values through env:"; fi
  if [ -z "$ref_body" ]; then
    ref_body="$body"
  else
    checks=$((checks + 1))
    diff -q "$ref_body" "$body" >/dev/null || fail "smoke run body differs between the two workflows"
  fi
done

# ---- behaviour of the extracted body
CASE=run-body
if [ -z "$ref_body" ]; then
  printf 'FAIL: %s (no smoke run step to execute; %d of %d assertion(s) failed)\n' "$NAME" "$failures" "$checks"
  exit 1
fi
image="$(yq '[.jobs.build.steps[] | select(.name == "Smoke-test the image")] | .[0].env.SMOKE_IMAGE' .github/workflows/reusable-container-build.yml)"
set +e
out="$(SMOKE_IMAGE="$image" SMOKE_PLATFORM=linux/arm64 \
  SMOKE_TEST_COMMAND='[ "$SMOKE_IMAGE" = "'"$image"'" ] && echo "SMOKE-SENTINEL $SMOKE_PLATFORM"' bash "$ref_body" 2>&1)"
rc=$?
set -e
eq "$rc" 0 "passing command exit"
checks=$((checks + 1)); grep -qF 'SMOKE-SENTINEL linux/arm64' <<<"$out" || fail "the command did not run with SMOKE_IMAGE and SMOKE_PLATFORM: $out"

set +e
SMOKE_IMAGE="$image" SMOKE_PLATFORM=linux/arm64 SMOKE_TEST_COMMAND='exit 3' bash "$ref_body" >/dev/null 2>&1
rc=$?
set -e
checks=$((checks + 1)); [ "$rc" -ne 0 ] || fail "a failing smoke command left the step green"

set +e
SMOKE_IMAGE="$image" SMOKE_PLATFORM=linux/arm64 SMOKE_TEST_COMMAND='false; echo after' bash "$ref_body" >/dev/null 2>&1
rc=$?
set -e
checks=$((checks + 1)); [ "$rc" -ne 0 ] || fail "a failing line inside the command was ignored (no errexit)"

if [ "$failures" -ne 0 ]; then
  printf 'FAIL: %s (%d of %d assertion(s) failed)\n' "$NAME" "$failures" "$checks"
  exit 1
fi
printf 'PASS: %s (%d assertion(s))\n' "$NAME" "$checks"
