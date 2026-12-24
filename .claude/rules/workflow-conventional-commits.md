---
paths:
  - ".github/workflows/reusable-enforce-conventional-commits.yml"
  - ".github/workflows/reusable-release-please.yml"
  - ".github/actions/squash-message-check/**"
  - ".github/tests/squash-message-check/**"
  - ".github/actions/closing-keyword-check/**"
  - ".github/tests/closing-keyword-check/**"
  - ".pre-commit-hooks.yaml"
---

# `reusable-enforce-conventional-commits.yml`

- **`reusable-enforce-conventional-commits.yml`** — auto-fixes PR titles to conventional commits format with 80+ verb-to-type mappings. Opt-in `squash-message-check: off|warn|error` (default `off`), only for repos with `squash_merge_commit_message = PR_BODY`, adds a second job that parses the squash commit with release-please's own parser before merge. Three things not to re-derive:
  - **The title comes from the API, not the event payload.** The job runs `needs: fix-pr-title` (with `!cancelled()` in its `if:`, so a title the fixer cannot repair does not skip the body check) on ubuntu-slim and reads title and body with `gh api repos/$REPO/pulls/$N`: the fixer's `GITHUB_TOKEN` edit starts no new run, so the payload can still hold the old title. `jq -c` keeps the JSON on one line, so no title or body can forge a `GITHUB_OUTPUT` line
  - **The check lives in `.github/actions/squash-message-check`, referenced fully qualified** (`laurigates/.github/.github/actions/squash-message-check@main`), like `scan-image`. The action npm-installs `@conventional-commits/parser` alone into `$RUNNER_TEMP` and runs `check.mjs`, which rebuilds the squash message with GitHub's wrap model: `<title> (#N)`, then the body hard-wrapped at 72 code points, lines under a column-0 fence left alone, wrapped lines losing their indentation. The wrap is what puts a mid-sentence call such as `name(` at a line start, where the parser reads a footer and throws; release-please 17.13.1 retries such a message with those lines indented, and `check.mjs` does the same, so only a title or a `BEGIN_NESTED_COMMIT` block that is not a conventional commit still fails. The parser stops at its first error, so when the title alone does not parse `check.mjs` parses the description again under a placeholder title (same line numbers, since the subject is one line); the job passes `title-reported: needs.fix-pr-title.result == 'failure'`, which turns the title error into a notice instead of a second failure
  - **`PARSER_VERSION` follows the release-please-action pin.** `googleapis/release-please-action@v5.0.4` in `reusable-release-please.yml` resolves release-please 17.13.1, which bundles parser 0.4.1; bump them together, and diff `src/commit.ts` between the two release-please versions, because `check.mjs` mirrors it

  `.github/tests/squash-message-check/run.sh` runs the action's shipped install and parse steps against fixture bodies, plus the job's validate and PR-read steps against a stub `gh`, and fails when the two pins drift. It needs node, npm and npm registry access

- **`closing-keyword-check` (opt-in `off|warn|error`, default `off`) and the `no-closing-keywords` pre-commit hook share `.github/actions/closing-keyword-check/check.sh`.** The hook (`.pre-commit-hooks.yaml`, stage `commit-msg`, `language: script`) runs it on the message file; the job runs it on every PR commit message from `gh api --paginate repos/$REPO/pulls/$N/commits` (at most 250 commits), because with `COMMIT_MESSAGES` squash those messages land in the squash body and close any issue a keyword references (claude-plugins#3801). Change the matching rules in `check.sh` only; `.github/tests/closing-keyword-check/run.sh` covers both callers. Consumers pin `rev:` to a commit SHA and track `main` with a `git-refs` Renovate custom manager, since this repo has no tags (`docs/pre-commit-hooks.md`)
