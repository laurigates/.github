# Issue Hygiene

Where follow-ups go in this repository, so the open count stops regrowing
(convergence run 2026-12-02: 35 opened against 31 closed in 28 days, most of
them one "verify the live run" issue per merged PR).

- **Live-run checks** a workflow change can only show in a caller's real run
  go as a line on the verification queue, #202, never a new issue. Name the
  PR, the caller and run to read, and what passing looks like.
- **Waiting on an upstream release** (claude-code-action, release-please-action,
  a claude-plugins PR): a line under the queue's upstream heading, not an issue
  labelled `blocked`. `blocked` needs a `blocked_by` issue link.
- **Everything else a PR leaves behind**: one rollup checklist issue per PR,
  per the global follow-up rule.
