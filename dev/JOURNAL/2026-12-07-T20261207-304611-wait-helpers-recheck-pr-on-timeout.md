---
status: Done
estimation: 1
source: owner approval ("file it"), job 1836, 2026-12-07
type: bug
description: CI and merge waits stall silently; the wait helper must re-check the PR and exit with a distinct code per outcome
claimed_by:
claimed_role:
scheduled: 2026-12-07
---

# T20261207-304611: Wait helpers re-check the PR on timeout and exit with distinct outcome codes

## Problem

- **Type**: bug
- Sub-agents hand CI or merge waits to a background watcher (Monitor or a `run_in_background` poll). When the watcher times out, exits, or its notification never arrives, the agent goes idle and nothing wakes it.
- Evidence, 2026-12-07:
  - Job 1826 (PR #819): checks green at 21:26Z, job idle about 2 h, merged at 23:34Z only after a dispatcher nudge.
  - Job 1830 (synxdb-build-pipeline PR #5697): `wait-merged.sh` timed out with auto-merge armed; the PR was DIRTY (a `queue.md` conflict) and the job returned NEEDS INPUT instead of handling it.
  - Jobs 1813 (PR #5679) and 1834 (PR #5699): `wait-merged.sh` timed out (approval landed after the review step); merge happened later.
- `address-pr/scripts/wait-merged.sh` only maps OPEN/MERGED/CLOSED; it never reads `mergeStateStatus` or the check rollup, so a timeout carries no cause.
- Wanted:
  - A helper re-reads the PR on timeout and completion and exits with a distinct code: merged, green-not-merged, checks-failed, conflict (DIRTY), still-pending (bounded total), blocked-on-approval.
  - `/address-pr` and `/drive` SKILL.md: act on that code in the same turn; never end a turn waiting on a notification without a live bounded watcher; budget exhausted means `NEEDS INPUT`/`STUCK`, not idle.
  - A DIRTY PR is rebased onto origin/main by the job; conflicts only in task/queue bookkeeping files resolve mechanically, anything else is `NEEDS INPUT`.
  - Deterministic bats tests for the outcome mapping with a stubbed `gh` (no network).
- Do not touch `hud/scripts/ledger.sh` (other jobs edit it).

## Closed (2026-12-07)

- Shipped in this PR (impl and close in one PR; design was the task's Problem section, approved in conversation by the owner's "file it").
- `address-pr/scripts/wait-pr.sh`: bounded poll, then re-reads the PR; distinct exits for merged, green-not-merged, checks-failed, conflict, behind, blocked-approval, still-pending, budget-exhausted, unreadable.
- `address-pr/scripts/rebase-pr.sh`: rebases a DIRTY PR onto origin/main; resolves a `dev/TODO/queue.md`-only conflict mechanically, any other file is exit 20 (`NEEDS INPUT`).
- `address-pr/SKILL.md` (§2.b, §2.c, §3.3) and `drive/SKILL.md` (Phase 5, Important Notes): act on the exit in the same turn; never end a turn waiting on a notification; a spent budget is `NEEDS INPUT` / `STUCK`.
- Tests: `tests/address_pr_wait_pr.bats` (24 cases, stubbed `gh` and local git repos, no network).
- Not done: `wait-merged.sh` keeps its old contract; `merge.sh --auto` still returns before the merge, callers follow it with `wait-pr.sh`.
- Quality probe: skipped (shell and docs only, no scanner configured).

## Skills invoked

- TDD (`superpowers:test-driven-development`): no, tests written alongside the script in the same pass
- Verification (`superpowers:verification-before-completion`): yes, bats run before commit
- Systematic debugging (`superpowers:systematic-debugging`): no, did not get stuck
- Receiving code review (`superpowers:receiving-code-review`): see PR comments
