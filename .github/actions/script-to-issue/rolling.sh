#!/usr/bin/env bash
# Update the open report of a rolling audit (.github/actions/script-to-issue,
# `rolling: 'true'`): one issue per condition, open for as long as it lasts.
#
#   findings (BODY_FILE not empty)   comment them on the newest matched issue
#   clean    (BODY_FILE empty)       close every matched issue with a comment
#
# The action calls this only when the guard matched an open report. Filing the
# first report is the action's own "Create the issue" step. The audit has
# already exited 0 here: an audit that could not run fails its own step, so it
# never reads as clean.
#
# Usage:
#   bash rolling.sh --matched 12,34 --body-file FILE --run-url URL
#
# Exit codes: 0 done, 1 gh failure, 2 usage error.

set -uo pipefail

MATCHED=""
BODY_FILE=""
RUN_URL=""

usage() {
  echo "Usage: rolling.sh --matched N[,N...] --body-file FILE --run-url URL" >&2
}

while [ $# -gt 0 ]; do
  case "$1" in
    --matched | --body-file | --run-url)
      if [ $# -lt 2 ]; then usage; exit 2; fi
      case "$1" in
        --matched) MATCHED="$2" ;;
        --body-file) BODY_FILE="$2" ;;
        --run-url) RUN_URL="$2" ;;
      esac
      shift 2 ;;
    *)
      echo "rolling.sh: unknown argument: $1" >&2
      usage
      exit 2 ;;
  esac
done

if ! [[ $MATCHED =~ ^[0-9]+(,[0-9]+)*$ ]] || [ -z "$RUN_URL" ]; then
  usage
  exit 2
fi
# A missing file is not a clean audit.
if [ ! -f "$BODY_FILE" ]; then
  echo "rolling.sh: body file '$BODY_FILE' not found" >&2
  exit 2
fi

REPO_ARGS=()
if [ -n "${GITHUB_REPOSITORY:-}" ]; then REPO_ARGS=(--repo "$GITHUB_REPOSITORY"); fi

IFS=, read -ra NUMBERS <<<"$MATCHED"
COMMENTED=""
CLOSED=()
FAILED=0

if [ -s "$BODY_FILE" ]; then
  # guard.sh lists the numbers in ascending order.
  newest="${NUMBERS[${#NUMBERS[@]} - 1]}"
  if gh issue comment "$newest" "${REPO_ARGS[@]}" --body-file "$BODY_FILE"; then
    COMMENTED="$newest"
  else
    echo "rolling.sh: failed to comment on #$newest" >&2
    FAILED=1
  fi
else
  for num in "${NUMBERS[@]}"; do
    if gh issue close "$num" "${REPO_ARGS[@]}" --reason completed --comment "Clean again as of $RUN_URL."; then
      CLOSED+=("$num")
    else
      echo "rolling.sh: failed to close #$num" >&2
      FAILED=1
    fi
  done
fi

echo "=== ROLLING REPORT ==="
echo "COMMENTED=$COMMENTED"
echo "CLOSED=$(IFS=,; echo "${CLOSED[*]}")"
echo "=== END ROLLING REPORT ==="
exit "$FAILED"
