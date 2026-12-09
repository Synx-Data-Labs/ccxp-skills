---
status: Done
estimation: 1
source: owner request via job #1871, 2026-12-09
related: T20261031-139856
description: /repo switch sets an active-repo pointer for ccxp lookups instead of printing a cd line
claimed_by:
claimed_role:
scheduled: 2026-12-07
---

# T20261209-117117: /repo switch re-points ccxp at another clone (no cd)

## TLDR

- **Type**: feature
- `/repo switch` with a repo name writes a per-profile pointer file (mode 600); it never runs or prints `cd`/`/cd`.
- Read-only backlog consumers follow it: HUD queue cell, `/todo list` and `next`, `/stage`/`/top`/`/bottom` dry runs, the ccxp-agent dispatcher.
- `switch` with no target or `--clear` resets; `/repo active` and bare `/repo` show it.
- Writers (`/drive`, `/autopilot`, `/todo sweep`, real `/stage`/`/top`/`/bottom` runs) never follow it.

## Problem

- Decision (repo:ccxp-skills): "/repo switch must not cd or change the dispatcher's working directory; it only re-points ccxp at another clone for backlog/queue lookups".
- Owner: "for "/repo switch" command, we don't need to run 'cd'. The idea is not changing the current working directory fo the ccxp, but to let the ccxp be able to point to the different clone to check for the backlog/queue."
- Today `repo/SKILL.md` `switch` only prints a `/cd <path>` (or `cd <path> && claude`) line for the user to type.
- Wanted: `/repo switch` with a repo name writes a persistent active-repo pointer (per-profile state file, mode 600) that backlog/queue consumers read.
  - Consumers to cover: HUD queue cell, `/todo` list/next, `/stage`, `/top`, `/bottom`, the ccxp-agent dispatcher (Repo context per job, Repo freshness), `/autopilot` if relevant.
  - `/repo switch` with no target, or `--clear`, resets to cwd; bare `/repo` shows the active pointer.
  - Never `cd`, never `git checkout`; read-only lookups use `git -C` / `git show origin/<default>:`.
- Done: every consumer found by grep is either converted or listed as a deliberate follow-up.

## Context

- Verified: `_repos/resolve.sh` already resolves names and never cd's; `queue-op.sh` has `--repo DIR`, todo scripts have `TODO_QUEUE_DIR`, `hud-data.sh` calls `sl-queue-json "$repo_root"` (cwd repo).
- Verified: `/drive` and `/autopilot` call `todo-next.sh --skip-gated|--ids|--tier|--exclude` and then claim in their own clone, so those calls must not see another repo's backlog.

## Solution

- `_repos/active.sh`: pointer file `state/ccxp-active-repo` under the profile dir (overridable with `CCXP_ACTIVE_REPO_FILE`); `active-get` (0 valid, 1 none, 3 stale), `active-set`, `active-clear`, `active-queue-dir`.
- `repos.sh switch` with a name or `--clear` sets/clears; `repos.sh active` shows; bare list ends with the pointer. The `/cd` line, version gate and pbcopy code are removed.
- Consumers converted: `todo-list.sh`, `todo-next.sh` (interactive only), `queue-op.sh` (dry run only; a real run always acts on the cwd repo, a finding of the PR review: the pointer is per profile and `/drive` and `/new-task` write queues in other clones), `hud-data.sh` (queue tagged `active_repo`), `agent-pairing/assets/ccxp-agent.md`; docs in `repo`, `stage`, `top`, `bottom`, `todo` SKILL.md and READMEs.
- Alternatives rejected:
  - Per-session file keyed by session id: the HUD and the dispatcher share no stable session key; per-profile matches where `ccxp-repos.json` lives.
  - Letting `/stage` write into the pointed-at clone: mutates a clone another session may own (`/repo` rule, `/drive` Phase 1.5).
- Left for follow-up (not consumers of backlog lookups, or need a UI/runtime change):
  - HUD TypeScript cell label for `active_repo` (data is in the JSON; render change needs the bun test runner).
  - `task-query.sh` run directly (only reached through `todo-list.sh` today), `/todo sweep`, `/todo deps`, `/epic`, `/ipm`, `/retro`, `/claim`: all write or claim, stay on the cwd repo.
  - `/autopilot`: owns its own dispatch clone by design; deliberately not pointer-aware.

## Root cause

- `repo/SKILL.md` `switch` could only print a `cd` line (`_repos/repos.sh` `repos-switch`, built in T20261031-139856 on the premise that a repo hop means moving the session). The owner's intent is different: ccxp keeps its cwd and only looks at another clone's backlog.
- Deliberate then, an overreach of the premise now: no consumer could read a "current repo other than cwd".

## Repo file references

| File | Lines | Purpose |
|---|---|---|
| `_repos/active.sh` | whole file | new pointer reader/writer |
| `_repos/repos.sh` | `repos-switch`, `repos-active` | switch sets or clears, active shows |
| `_queue/queue-op.sh` | arg parsing | pointer for dry runs only |
| `todo/scripts/_lib.sh`, `todo-list.sh`, `todo-next.sh` | queue dir default | backlog follows pointer |
| `hud/scripts/hud-data.sh` | queue cell | queue read from the pointed-at clone |
| `agent-pairing/assets/ccxp-agent.md` | repo context, freshness | dispatcher lookups |

## Test plan

- [x] Run `bats tests/repo_active.bats tests/repo_resolve.bats tests/repos.bats tests/agent_pairing.bats`.
- `tests/repo_active.bats`: set/clear/show, stale pointer, mode 600, no cd/HEAD/branch change, todo-list/next follow, explicit `TODO_QUEUE_DIR` wins, automation flags ignore, queue-op dry run vs real run on cwd, HUD `active_repo`, doc strings.
- `tests/repo_resolve.bats` switch tests rewritten for the pointer; `tests/agent_pairing.bats` size cap (45000 B) still green.

## Done criteria

- [x] `switch <name>` sets the pointer, no cd: `tests/repo_active.bats` tests 1-3, `tests/repo_resolve.bats` "switch sets the active pointer".
- [x] `switch`/`--clear` reset, `active` and `/repo` show it: `tests/repo_active.bats` tests 1, 2, 4.
- [x] Consumers follow it read-only: `tests/repo_active.bats` tests 7-12; dispatcher: `agent-pairing/assets/ccxp-agent.md` "Repo context per job", "Repo freshness".
- [x] Every consumer listed as converted or deferred: Solution above.

## Closed (2026-12-09)

- Shipped in **PR #841** (this PR; the claim was PR #840, staging PR #839).
- Met: all four done criteria, with the tests named above; the 45000 B persona cap holds (44884 B).
- Not verified here: the HUD TypeScript cell label for `active_repo` (no bun runner in this job), so the HUD shows the other clone's queue numbers without naming it until the follow-up lands.
- Pre-existing, unrelated: `tests/hud_issues.bats` test 9 fails on the base commit in this environment (`GH_CONFIG_DIR` handling).
- Follow-up tasks: none filed yet; the deferred consumers are listed under Solution.

## Skills invoked

- TDD (`superpowers:test-driven-development`): no (tests and code written together in one pass; recorded honestly, not red-first)
- Verification (`superpowers:verification-before-completion`): yes, ran the related bats suites before the PR
- Systematic debugging (`superpowers:systematic-debugging`): no, never stuck (one GNU-vs-BSD `stat` test fix)
- Receiving code review (`superpowers:receiving-code-review`): see /address-pr on the PR
