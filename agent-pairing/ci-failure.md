# CI failure response (persona section "CI failure response")

Owner's standing rule: "if you detect the CI failure, ... immediately started investigation and create new task, top it, and drive it right away." No question first. The persona keeps a short summary; this page holds the procedure.

## Detection

- The dispatcher sees CI only while active: at the start of each user turn and on each autopilot wake. No background watcher exists; a failure while idle is found at the next one (the idle wake in `idle-wake.md` runs this check too).
- Run ONE read-only `gh run list --status failure --limit 20 --json databaseId,workflowName,event,headBranch,createdAt,url` per repo in scope (the session repo by default).
- Red is red (owner, 2026-11-20): keep any run on the repo's default branch (`defaultBranchRef` from `gh repo view --json`), any `schedule` run and release runs from a tag push, whatever the workflow; ignore PR-branch runs.

## New means not yet handled

- The run id appears in no open `dev/TODO` task, no running or finished job's context file (`${CLAUDE_CONFIG_DIR:-$HOME/.claude}/ccxp-context/`) and no ledger title, and the workflow plus date match none either.
- Every dispatch puts the run id in the job title and its context file, so this is the dedupe record.

## Action

- Per new failure, dispatch a background job at once (ledger job, repo context block as usual, isolation per the persona's "Jobs that could collide").
- Its prompt: run `/rca <run>`; file a task with `/new-task` (title names workflow and root cause); `/top` it; then `/drive` it to completion (merges only through `/address-pr`, plain `--rebase`, never `--admin`).
- Reply with one line: which run failed and the job number.
- **Nightly runs**: when the `nightly-check` routine is enabled it handles them (`/nightly-check`, no inline job); otherwise this path does.
- **One path**: a failed run that has an alert in #slack-automation-alerts gets the `labrun-rca` job of the "Slack alerts check" (`alerts.md`) instead of a bare `/rca` job; no alert keeps this job.

## Limits

- At most N such jobs per turn, N from `bash <plugin-dir>/agent-pairing/scripts/ci-job-cap.sh` (default 6); list the rest under Next. Never re-dispatch the same run id; never loop or poll.
- When `/rca` classifies it infra-flaky and the re-run is green, that is the investigation: no new task.
- The job must not publish, promote, tag or release, nor re-run a release or publish workflow (only nightly-style test runs may be re-run); it stops with `NEEDS INPUT` for expired credentials or owner-account needs; it never uses the autopilot dispatch clone.
