"""Job-level gates of the Claude review and analysis workflows (laurigates/.github#220).

A job skipped by its `if:` starts no runner and bills nothing; a job that
starts and then skips in a step bills a full minute. The gates moved into
`if:` must therefore never skip a run the in-job step would have let
through, or a scan the caller configured silently stops. For each workflow
this evaluates the shipped job `if:` (gh_expr.py) and runs the shipped step
body over the same matrix, and requires:

  safety    job `if:` false  =>  the step refuses too
  coverage  for the inputs the gate claims to cover, the two agree exactly
  teeth     the gate skips at least one case at job level

It also pins the `runner` input of reusable-claude-review.yml.
"""

import itertools
import json
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gh_expr import evaluate, truthy  # noqa: E402

NAME = "claude-job-gates"
WORKFLOWS = ".github/workflows"
failures = 0
checks = 0


def fail(case, msg):
    global failures
    failures += 1
    print(f"  FAIL [{case}] {msg}")


def check(cond, case, msg):
    global checks
    checks += 1
    if not cond:
        fail(case, msg)


def load(path):
    out = subprocess.run(["yq", "-o=json", ".", path], check=True, capture_output=True, text=True)
    return json.loads(out.stdout)


def defaults(wf):
    inputs = (wf.get("on") or wf.get(True) or {}).get("workflow_call", {}).get("inputs", {})
    return {k: v.get("default") for k, v in inputs.items()}


def run_step(body, env, tmp):
    script = os.path.join(tmp, "step.sh")
    out = os.path.join(tmp, "output")
    with open(script, "w") as fh:
        fh.write(body)
    open(out, "w").close()
    full = {"PATH": os.environ["PATH"], "HOME": tmp, "GITHUB_OUTPUT": out}
    full.update(env)
    proc = subprocess.run(["bash", script], env=full, capture_output=True, text=True, stdin=subprocess.DEVNULL)
    with open(out) as fh:
        lines = fh.read().splitlines()
    return proc.returncode, lines, proc.stderr


def has_space(s):
    return any(c.isspace() for c in s)


# ---------------------------------------------------------------- review
def check_review(tmp):
    path = f"{WORKFLOWS}/reusable-claude-review.yml"
    wf = load(path)
    case = "claude-review/runner"
    d = defaults(wf)
    job = wf["jobs"]["review"]
    check(d.get("runner") == "ubuntu-slim", case, f"runner default is {d.get('runner')!r}, expected 'ubuntu-slim'")
    check(job.get("runs-on") == "${{ vars.SELF_HOSTED_RUNNER || inputs.runner }}", case, f"runs-on is {job.get('runs-on')!r}, expected '${{{{ vars.SELF_HOSTED_RUNNER || inputs.runner }}}}'")

    case = "claude-review/skip_authors default"
    sa = d.get("skip_authors") or ""
    entries = [e.lower() for e in sa.split(",")]
    for bot in ("laurigates-claude-config-sync[bot]", "laurigates-renovate[bot]"):
        check(bot in entries, case, f"default {sa!r} does not list {bot}")
    check(not has_space(sa), case, f"default {sa!r} holds whitespace, which the job-level gate cannot match")

    gate = [s for s in job["steps"] if s.get("id") == "gate"]
    check(len(gate) == 1 and "run" in gate[0], "claude-review/gate", "no single step with id 'gate' and a run: body")
    if not gate:
        return
    body = gate[0]["run"]
    expr = job.get("if") or "true"

    authors = ["laurigates", "laurigates-renovate[bot]", "Laurigates-Renovate[Bot]",
               "laurigates-claude-config-sync[bot]", "renovate[bot]", "laurigates-renovate", ""]
    lists = [sa, "", "laurigates-renovate[bot]", "a[bot], laurigates-renovate[bot]",
             "a[bot]\nlaurigates-renovate[bot]", "laurigates-renovate", "x[bot],,y[bot]"]
    job_skips = 0
    for author, skip_authors in itertools.product(authors, lists):
        case = f"claude-review/author={author!r}/skip_authors={skip_authors!r}"
        inputs = dict(d, skip_authors=skip_authors)
        event = {"pull_request": {"number": 7, "user": {"login": author}}} if author else {}
        ctx = {"inputs": inputs, "github": {"actor": "laurigates", "head_ref": "feat/x", "event": event,
                                            "event_name": "pull_request" if author else "workflow_dispatch"}}
        runs = truthy(evaluate(expr, ctx))
        rc, lines, err = run_step(body, {"PR": "7" if author else "", "AUTHOR": author, "SKIP_AUTHORS": skip_authors,
                                         "SKIP_PATHS": "", "REPO": "o/r", "GH_TOKEN": "x"}, tmp)
        check(rc == 0, case, f"gate step exited {rc}: {err[:200]}")
        step_runs = "run=true" in lines
        check(("run=true" in lines) != ("run=false" in lines), case, f"gate step wrote {lines}")
        if not runs:
            job_skips += 1
            check(not step_runs, case, "job if: skips a run the gate step would let through")
        if not has_space(skip_authors):
            check(runs == step_runs, case, f"job if: says run={runs}, gate step says run={step_runs}")
    check(job_skips > 0, "claude-review/teeth", "the job if: never skipped a listed author")

    # The clauses that were already there still hold.
    base = {"inputs": d, "github": {"actor": "laurigates", "head_ref": "feat/x", "event_name": "pull_request",
                                    "event": {"pull_request": {"number": 7, "user": {"login": "laurigates"}}}}}
    check(truthy(evaluate(expr, base)), "claude-review/human", "a human PR is skipped")
    rp = json.loads(json.dumps(base))
    rp["github"]["head_ref"] = "release-please--branches--main"
    check(not truthy(evaluate(expr, rp)), "claude-review/release-please", "a release-please PR is not skipped")
    ga = json.loads(json.dumps(base))
    ga["github"]["actor"] = "github-actions[bot]"
    check(not truthy(evaluate(expr, ga)), "claude-review/github-actions", "a github-actions[bot] run is not skipped")


# ---------------------------------------------------------------- analysis
def analysis_workflows():
    out = []
    for name in sorted(os.listdir(WORKFLOWS)):
        if not (name.startswith("reusable-") and name.endswith((".yml", ".yaml"))):
            continue
        path = f"{WORKFLOWS}/{name}"
        with open(path) as fh:
            if "--json-schema" not in fh.read():
                continue
        out.append(path)
    return out


def check_analysis(tmp):
    paths = analysis_workflows()
    check(len(paths) >= 6, "analysis/scan", f"found {len(paths)} --json-schema workflows, expected at least 6")
    actors = ["laurigates", "laurigates-renovate[bot]", "claude[bot]", "Claude[Bot]", "github-actions[bot]",
              "dependabot[bot]", "laurigates-claude-config-sync[bot]"]
    authors = ["", "laurigates", "laurigates-renovate[bot]", "claude[bot]", "laurigates-claude-config-sync[bot]"]
    for path in paths:
        short = os.path.basename(path)
        wf = load(path)
        d = defaults(wf)
        default_bots = d.get("allowed-bots")
        lists = [default_bots, "renovate", "laurigates-renovate", "laurigates-renovate[bot]", "*",
                 " laurigates-renovate[bot] , claude[bot]", f"{default_bots},laurigates-renovate"]
        jobs = [(k, j) for k, j in wf["jobs"].items() if any(s.get("id") == "actor" for s in j.get("steps", []))]
        check(len(jobs) == 1, f"{short}/actor-job", f"{len(jobs)} jobs carry an 'actor' step, expected 1")
        if len(jobs) != 1:
            continue
        job_name, job = jobs[0]
        expr = job.get("if") or "true"
        body = next(s for s in job["steps"] if s.get("id") == "actor")["run"]
        job_skips = 0
        for actor, author, bots in itertools.product(actors, authors, lists):
            case = f"{short}/actor={actor}/author={author!r}/allowed-bots={bots!r}"
            inputs = dict(d)
            inputs["allowed-bots"] = bots
            event = {"pull_request": {"draft": False, "user": {"login": author}}} if author else {}
            ctx = {"inputs": inputs, "github": {"actor": actor, "event_name": "pull_request" if author else "workflow_dispatch",
                                                "event": event}}
            runs = truthy(evaluate(expr, ctx))
            rc, lines, err = run_step(body, {"ACTOR": actor, "AUTHOR": author, "ALLOWED_BOTS": bots}, tmp)
            check(rc == 0, case, f"actor step exited {rc}: {err[:200]}")
            step_allows = "allowed=true" in lines
            if not runs:
                job_skips += 1
                check(not step_allows, case, "job if: skips a run the actor step would let through")
            if bots == default_bots:
                check(runs == step_allows, case, f"job if: says run={runs}, actor step says allowed={step_allows}")
        check(job_skips > 0, f"{short}/teeth", "the job if: never skipped a refused bot")

        # A human PR still runs; a draft and claude-scan: false keep their own skips.
        human = {"inputs": d, "github": {"actor": "laurigates", "event_name": "pull_request",
                                         "event": {"pull_request": {"draft": False, "user": {"login": "laurigates"}}}}}
        check(truthy(evaluate(expr, human)), f"{short}/human", f"job {job_name} skips a human PR")
        if "draft" in expr:
            draft = json.loads(json.dumps(human))
            draft["github"]["event"]["pull_request"]["draft"] = True
            check(not truthy(evaluate(expr, draft)), f"{short}/draft", "a draft PR is no longer skipped")
        if "claude-scan" in d:
            off = json.loads(json.dumps(human))
            off["inputs"] = dict(d, **{"claude-scan": False})
            check(not truthy(evaluate(expr, off)), f"{short}/claude-scan", "claude-scan: false no longer skips the scan job")


def check_evaluator():
    # Controls for the evaluator itself: the semantics the gates rely on.
    ctx = {"inputs": {"a-b": "X[Bot],y"}, "github": {"actor": "x[bot]"}}
    cases = [
        ("contains(format(',{0},', inputs.a-b), format(',{0},', github.actor))", True),
        ("endsWith(github.actor, '[BOT]')", True),
        ("github.event.pull_request.user.login == ''", True),
        ("!contains('a,b', 'c') && 'x' || 'y'", "x"),
        ("format('{{0}}{0}', 'v')", "{0}v"),
        ("inputs.a-b != 'x[bot],Y'", False),
    ]
    for src, want in cases:
        got = evaluate(src, ctx)
        check(got == want, "evaluator", f"{src} -> {got!r}, expected {want!r}")


def main():
    with tempfile.TemporaryDirectory() as tmp:
        check_evaluator()
        check_review(tmp)
        check_analysis(tmp)
    if failures:
        print(f"FAIL: {NAME} ({failures} of {checks} assertion(s) failed)")
        sys.exit(1)
    print(f"PASS: {NAME} ({checks} assertion(s))")


if __name__ == "__main__":
    main()
