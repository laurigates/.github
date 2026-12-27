# Reusable Workflows

Call these from any repo using `uses: laurigates/.github/.github/workflows/<name>.yml@main`.
Each workflow file under [`.github/workflows/`](../.github/workflows/) declares
its inputs and secrets under `on.workflow_call`.

### Infrastructure

| Workflow | Description |
|----------|-------------|
| `reusable-container-build.yml` | PR phase: build and push `:next-{version}` pre-release image to GHCR; optional `runner` and pre-push `smoke-test-command` ([below](#runner-and-smoke-test-container)) |
| `reusable-container-release.yml` | Release phase: promote pre-built image to semver tags (or fallback rebuild) + Trivy scan; same `runner` and smoke-test inputs, smoke test on the rebuild path only |
| `reusable-release-please.yml` | Automated releases via release-please (+ missed-release guard) |
| `reusable-auto-merge-image-updater.yml` | Auto-merge ArgoCD Image Updater PRs |
| `reusable-fix-release-conflicts.yml` | Auto-resolve release-please merge conflicts |
| `reusable-clear-autorelease-labels.yml` | Manual escape hatch: strip a stale `autorelease: pending` label from closed PRs when a failed release step keeps release-please retrying it |
| `reusable-npm-publish.yml` | Publish an npm package with OIDC trusted publishing (no `NPM_TOKEN`); the caller grants `id-token: write` |
| `reusable-sync-ai-rules.yml` | Sync the AI coding rules in this repo's `.rulesync/` into the caller as a PR, via rulesync |
| `reusable-changelog-review.yml` | Weekly Claude Code changelog triage: gate on new upstream versions, open a tracking issue + version-ratchet PR, optionally auto-merged (`auto-merge-ratchet`; caller supplies the analyzer script) |
| `reusable-renovate.yml` | Renovate runner on a GitHub App token; the optional `ANTHROPIC_API_KEY` secret adds an `api.anthropic.com` host rule for a caller whose custom datasource reads the Anthropic API (this repo's model tracking reads models.dev and needs none) |

### Build & Test

| Workflow | Description |
|----------|-------------|
| `reusable-bun-ci.yml` | Pull-request gate for bun/TypeScript repos: `bun install --frozen-lockfile`, then the repo's own typecheck (opt-in), test and build commands; optional coverage artifact; no secrets. Inputs: [bun-ci.md](bun-ci.md) |

### Pull requests and issues

These change PRs or issues on their own, so a contributor may see their effect
without having called anything.

| Workflow | Description |
|----------|-------------|
| `reusable-enforce-conventional-commits.yml` | Rewrites a PR title into conventional-commit form; optional squash-message parse check ([releases.md](releases.md#squash-commit-parse-check)); optional closing-keyword check over PR commit messages ([pre-commit-hooks.md](pre-commit-hooks.md)) |
| `reusable-merge-method.yml` | Posts a `merge-method` check naming the merge button to press and applies a `merge:rebase` / `merge:squash` label ([releases.md](releases.md#merge-method)) |
| `reusable-issue-labels.yml` | Applies type and routing labels from the repo's taxonomy, clears `blocked`, audits label gaps; no model ([issue-labels.md](issue-labels.md)) |
| `reusable-auto-resolve-conflicts.yml` | On each push to the base, merges the base into every conflicting PR and has Claude resolve the conflicts |
| `reusable-auto-fix.yml` | Analyzes a failed CI run and either pushes a fix or reports the cause in a PR comment (an issue when the branch has no PR), with loop protection |

### Review and mentions

| Workflow | Description |
|----------|-------------|
| `reusable-claude.yml` | Claude Code @-mention support in issues and PRs |
| `reusable-claude-review.yml` | Claude Code review of each PR on `ubuntu-slim` by default (`runner` input); skips release-please PRs, `github-actions[bot]` runs, and PRs by `skip_authors` (default: the claude-config-sync and laurigates-renovate Apps) before a runner starts |
| `reusable-opencode.yml` | `/opencode` (or `/oc`) mentions in issue and PR review comments |
| `reusable-opencode-review.yml` | Review of each PR with an OpenCode model; needs `OPENCODE_API_KEY` |

### Security (Claude-powered)

| Workflow | Description |
|----------|-------------|
| `reusable-security-owasp.yml` | OWASP Top 10 static analysis |

### Security (no model)

| Workflow | Description |
|----------|-------------|
| `reusable-security-secrets.yml` | Secret scan with gitleaks over the commits a change adds; fails on a finding. Needs no secret |
| `reusable-security-deps.yml` | Dependency vulnerability audit with osv-scanner: each advisory group and its CVSS score in the job summary and as annotations; outputs `vulnerabilities` and `critical` (CVSS 7.0 or higher); `fail-on-high` fails the run on a critical one. Needs no secret |

### Quality (Claude-powered)

| Workflow | Description |
|----------|-------------|
| `reusable-quality-code-smell.yml` | Code smell and anti-pattern detection |
| `reusable-quality-async.yml` | Async pattern validation |
| `reusable-quality-typescript.yml` | TypeScript strictness analysis |

### Accessibility (Claude-powered)

| Workflow | Description |
|----------|-------------|
| `reusable-a11y-aria.yml` | ARIA pattern correctness |
| `reusable-a11y-wcag.yml` | WCAG 2.1 compliance check |

### Superseded and draft runs (code smell, ARIA, WCAG)

`reusable-quality-code-smell.yml`, `reusable-a11y-aria.yml` and `reusable-a11y-wcag.yml` skip draft pull requests, and a new push to a pull request cancels that workflow's analysis still running for the previous push. The job bills for the whole time it waits on the model, so both cut paid minutes. To get a run when a draft is marked ready, list `ready_for_review` in the caller's `types:`:

```yaml
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]
```

### Bot gate before the runner (analysis workflows)

The six Claude analysis workflows (security, quality, accessibility) skip a run in the job `if:`, so no runner starts and no minute is billed, when the actor or the PR author is a bot (`[bot]` login) that `allowed-bots` does not list. This applies while `allowed-bots` is its default; with any other value the `Check actor is allowed` step makes the same decision after the runner starts, as before. A skipped job reports as skipped, which satisfies a required status check.

### Self-hosted runner per repository

Set the repository variable `SELF_HOSTED_RUNNER` to a runner label (`truenas`) and every job of these reusable workflows runs on that repository's own runner; unset it and they return to GitHub's runners. The value replaces the `runner` input too. Set it only in a private repository that has such a runner registered: a public repository would run pull requests from strangers on that machine, so unset it before making a repository public.

`reusable-container-build.yml`, `reusable-container-release.yml` and `reusable-renovate.yml` need a Docker daemon and `reusable-npm-publish.yml` needs a GitHub-hosted runner for trusted publishing, so all four ignore the variable.

A repository's own workflows opt in the same way: `runs-on: ${{ vars.SELF_HOSTED_RUNNER || 'ubuntu-slim' }}`.

### Runner and smoke test (container)

`reusable-container-build.yml` and `reusable-container-release.yml` take `runner` (default `ubuntu-latest`; it needs a Docker daemon, so not `ubuntu-slim`) and an optional smoke test. Set `smoke-test-command` to a shell command; one platform of the image (`smoke-test-platform`, default `linux/arm64`, emulated by QEMU on an amd64 runner) is built into the runner's Docker daemon and the command runs against `$SMOKE_IMAGE` before anything is pushed. A non-zero exit fails the job. The release workflow runs it only when it rebuilds; a promoted image is the one the build workflow already tested.

```yaml
    with:
      image-name: laurigates/my-app
      smoke-test-command: |
        docker run -d --name smoke --platform "$SMOKE_PLATFORM" -p 3000:3000 "$SMOKE_IMAGE"
        for _ in $(seq 1 120); do curl -fsS http://localhost:3000/health && exit 0; sleep 1; done
        docker logs smoke; exit 1
```

### Composite actions

| Action | Description |
|--------|-------------|
| `actions/script-to-issue` | Scheduled audit to one issue: provisions the audit's label, skips while its previous report is open (or supersedes last period's, or with `rolling: 'true'` comments on it and closes it once clean), runs a script, and files its stdout with a `## Processing` section. Empty stdout files nothing. Used as `uses: laurigates/.github/.github/actions/script-to-issue@main` |

## Usage Example

```yaml
# In your repo's .github/workflows/container-build.yml
name: Build and release container

on:
  push:
    tags: ['my-app-v*.*.*']
  pull_request:
    branches: [main]

jobs:
  build:
    if: startsWith(github.head_ref, 'release-please--branches--main')
    uses: laurigates/.github/.github/workflows/reusable-container-build.yml@main
    with:
      image-name: laurigates/my-app

  release:
    if: github.event_name == 'push'
    uses: laurigates/.github/.github/workflows/reusable-container-release.yml@main
    with:
      image-name: laurigates/my-app
      tag-prefix: my-app-v

  security:
    if: github.event_name == 'pull_request'
    uses: laurigates/.github/.github/workflows/reusable-security-owasp.yml@main
    secrets:
      CLAUDE_CODE_OAUTH_TOKEN: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
```

`tag-prefix` must prefix every release tag the caller triggers on: the release workflow strips it and derives all image tags from what remains (`my-app-v1.2.3` → `1.2.3`, `1.2`, `1`, `latest`; a pre-release such as `my-app-v1.2.3-rc.1` → `1.2.3-rc.1` only). A tag the prefix does not match fails the run with an `::error::`.
