#!/usr/bin/env bash
# Reject GitHub closing keywords that reference an issue in a commit message.
#
# GitHub closes an issue when a commit whose message says e.g. "Fixes #12"
# lands on the default branch, whatever the pull request body says. With
# squash_merge_commit_message = COMMIT_MESSAGES the branch commits' messages
# become the squash body, so one stray keyword in any commit closes the issue
# (laurigates/claude-plugins#3801). Closing belongs in the PR body; commits use
# "Refs #N".
#
# Matched: close/closes/closed, fix/fixes/fixed, resolve/resolves/resolved, any
# case, an optional colon, whitespace, then #N, owner/repo#N, GH-N or a
# github.com issue/pull URL. Before #N the whitespace is optional ("Fixes#12"). A keyword inside a longer word ("prefixes #3") or
# not directly followed by a reference ("fixed in #3") is allowed, as GitHub
# does not close on those.
#
# Lines starting with "#" are skipped (git strips them as comments), and so is
# everything from git's scissors line down (`git commit --verbose`).
#
# Usage: check.sh FILE...   (pre-commit's commit-msg stage passes one file)
# Exit:  0 clean, 1 a closing keyword found, 2 usage error.
set -euo pipefail

if [ "$#" -eq 0 ]; then
  echo "usage: $0 COMMIT_MSG_FILE..." >&2
  exit 2
fi

PATTERN='(^|[^[:alnum:]_])(close[sd]?|fix(e[sd])?|resolve[sd]?):?([[:space:]]*#[0-9]+|[[:space:]]+([[:alnum:]_.-]+/[[:alnum:]_.-]+#[0-9]+|https?://github\.com/[^/[:space:]]+/[^/[:space:]]+/(issues|pull)/[0-9]+|gh-[0-9]+))'

found=0
for file in "$@"; do
  # Number the lines a commit keeps: stop at the scissors line, skip comments.
  numbered=$(awk '
    /^# -+ >8 -+$/ { exit }
    /^#/ { next }
    { print NR ":" $0 }
  ' "$file")
  [ -n "$numbered" ] || continue
  hits=$(grep -iE -- "$PATTERN" <<<"$numbered" || true)
  [ -n "$hits" ] || continue
  found=1
  while IFS= read -r hit; do
    echo "$file:$hit"
  done <<<"$hits"
done

if [ "$found" -eq 1 ]; then
  cat >&2 <<'EOF'

A closing keyword in a commit message closes the issue when the commit lands
on the default branch, whatever the PR body says. Use "Refs #N" in commits and
put "Fixes #N" / "Closes #N" in the pull request body only.
EOF
  exit 1
fi
