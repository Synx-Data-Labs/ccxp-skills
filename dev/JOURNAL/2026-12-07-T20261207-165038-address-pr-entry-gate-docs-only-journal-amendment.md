---
status: Done
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
owner: Shine
type: bug
description: /address-pr entry gate returns verdict unknown (exit 22) for a docs-only PR that amends a closed task's journal record; allow it or give a clear verdict
claimed_by:
claimed_role:
scheduled: 2026-12-07
---

# T20261207-165038: `/address-pr` entry gate says `unknown` for a docs-only journal amendment on a closed task

## Problem

- **Type**: bug
- Seen on 75033us/pointer PR 834: a docs-only PR that amends the `dev/JOURNAL/` record of an already-closed task. The entry gate emitted verdict `unknown` and exit 22 ("ownership unresolvable"), so `/address-pr` could not proceed.
- Suspected cause (confirm in design): ownership comes from `task_claim.sh pr-owner` (`entry-gate.sh:82-90`); an answer outside `mine|untracked|free|new|owned:*` falls into the `*)` arm (`unknown`, exit 22). `pr-owner` already has handling for a task link that points at a post-move `dev/JOURNAL/` path (`_session/task_claim.sh` ~797-807), so first reproduce the PR 834 shape and find which branch returned the unexpected answer.
- Options to decide in design:
  - Treat a PR whose changed files are only under `dev/JOURNAL/` (and the task is closed) as `untracked`/`mine` (exit 0), or
  - keep a failing verdict but a distinct, clear one (e.g. `closed-task`) with its own exit code and a message saying why.
- Done when:
  - a docs-only journal amendment on a closed task passes the gate (or gets the clear verdict), with a `tests/` case reproducing the PR 834 shape;
  - a code PR on a closed task and a genuinely unresolvable ownership still return `unknown` / 22;
  - the exit-code table in the script header and `address-pr/SKILL.md` match.

## Design

Design approved in-conversation 2026-12-07 (owner: "sure, go ahead"; /drive request).

- Root cause (verified by reading the code): a closed task's file lives in `dev/JOURNAL/`, but `_tc_resolve_task_location` and its head-ref fallback only search `dev/TODO` and `dev/PARKING`, so `_tc_pr_owner` printed `unknown` (entry gate exit 22) for the PR 834 shape.
- Chosen option: answer `untracked` (exit 0) when the task file is in `dev/JOURNAL/` on main AND every file the PR changes is under `dev/JOURNAL/` (`_tc_pr_is_journal_amendment`, fail closed on any API error). Rejected: a new verdict and exit code (every caller would need a new branch for a case that has nothing to claim).
- Hard merge gate (owner question, job 1817 chained a merge after a failed `pre-merge-check.sh` on PR #810): new `address-pr/scripts/merge.sh` runs the gate and calls `gh pr merge` only on exit 0 (exit 30 otherwise); `address-pr/SKILL.md` §3.3 now requires it.

## Closed (2026-12-07)

- Shipped in the PR from branch `t20261207-165038-impl` (ccxp-skills).
- Done criteria: journal amendment on a closed task passes the gate: `tests/task_claim.bats` "docs-only journal amendment of a closed task -> untracked (PR 834 shape)"; code PR on a closed task and an unresolvable ownership stay `unknown`: same file, three more tests; exit-code docs: `entry-gate.sh` header, `address-pr/SKILL.md` §1 and §1.6, `task_claim.sh` verb comment.
- Merge gate: `tests/address_pr_merge.bats` (gate failure exits 30, `gh pr merge` never called).
- Note for the owner: ccxp-skills `main` has NO branch protection, so GitHub enforces nothing when a gate fails; `merge.sh` is the only enforcement. Recommend enabling required status checks (and the approval gate) on `main`. No repo settings were changed.
- Quality probe: not run (docs-heavy bash change, record-only).

## Skills invoked

- TDD (`superpowers:test-driven-development`): no (tests written alongside the change, not red-first)
- Verification (`superpowers:verification-before-completion`): yes, bats run before PR
- Systematic debugging: no, did not get stuck
- Receiving code review: no, see PR for findings
