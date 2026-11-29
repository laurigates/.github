# pre-commit hooks

This repository publishes pre-commit hooks in [`.pre-commit-hooks.yaml`](../.pre-commit-hooks.yaml). Each hook runs a script that a composite action here also runs, so the local hook and the CI check share one implementation.

| Hook id | Stage | Script | CI counterpart |
|---|---|---|---|
| `no-closing-keywords` | `commit-msg` | `.github/actions/closing-keyword-check/check.sh` | `closing-keyword-check` input of `reusable-enforce-conventional-commits.yml` |

## `no-closing-keywords`

GitHub closes an issue when a commit whose message carries a closing keyword (`close`, `fix`, `resolve` and their `-s`/`-d` forms) followed by an issue reference lands on the default branch. The PR body does not matter. With `squash_merge_commit_message = COMMIT_MESSAGES`, every branch commit message becomes part of the squash body, so one stray keyword in any commit closes the issue. In laurigates/claude-plugins#3801 a commit body closed an issue that the PR body only referenced with `Refs`.

The hook rejects such a line. Commits use `Refs #N`; closing keywords go in the PR body only. A keyword inside a longer word (`prefixes #3`), one not directly followed by a reference (`fixed in #3`), git comment lines and everything below git's scissors line are allowed.

### Consuming it

```yaml
default_install_hook_types: [pre-commit, commit-msg]
repos:
  - repo: https://github.com/laurigates/.github
    rev: <40-hex commit SHA on main>
    hooks:
      - id: no-closing-keywords
```

`default_install_hook_types` must list `commit-msg`, or a plain `pre-commit install` does not install the hook. After adding it, run `pre-commit install` again in existing clones.

### Keeping the rev current

This repository has no tags. Renovate's pre-commit manager looks up tags, so it cannot bump the rev. A consumer tracks `main`'s digest with a `git-refs` custom manager, the same pattern this repo's `renovate.json` uses for `plugins-ref`:

```json
{
  "customType": "regex",
  "description": "laurigates/.github pre-commit hook rev: follows the head of main (the repo has no tags).",
  "managerFilePatterns": ["/(^|/)\\.pre-commit-config\\.ya?ml$/"],
  "matchStrings": [
    "repo: https://github\\.com/laurigates/\\.github\\s+rev: (?<currentDigest>[0-9a-f]{40})"
  ],
  "currentValueTemplate": "main",
  "depNameTemplate": "laurigates/.github",
  "packageNameTemplate": "https://github.com/laurigates/.github",
  "datasourceTemplate": "git-refs"
}
```

Also exclude the dependency from the pre-commit manager, which would otherwise read the SHA as a version and find no tags: a `packageRules` entry with `"matchManagers": ["pre-commit"]`, `"matchPackageNames": ["laurigates/.github"]`, `"enabled": false`.

### The server-side backstop

A local hook does not cover commits made without it: bots, cloud sessions without `pre-commit install`, or `--no-verify`. Callers of `reusable-enforce-conventional-commits.yml` can set `closing-keyword-check: error` (or `warn`) to run the same script over every commit message in the PR. The default is `off`.
