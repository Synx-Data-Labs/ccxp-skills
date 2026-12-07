---
status: In Progress
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
owner: Shine
type: bug
description: /address-pr entry gate returns verdict unknown (exit 22) for a docs-only PR that amends a closed task's journal record; allow it or give a clear verdict
claimed_by: cc1-50ac6891:14cd0157ee09d8f8
claimed_role: interactive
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
