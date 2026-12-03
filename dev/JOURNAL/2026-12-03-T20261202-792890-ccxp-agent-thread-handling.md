---
status: Done
estimation: 1
source: this conversation, 2026-12-02
related: T20261028-273649
description: Threads (slug) plus tasks (T id) replace n/r refs for the owner in ccxp-agent replies, ledger and HUD
claimed_by:
claimed_role:
scheduled: 2026-11-30
---

# T20261202-792890: Add thread handling to ccxp-agent (thread + task replace n and r)

## TLDR

- **Type**: feature
- **Problem**: the owner juggles n/r/k/s refs and cannot answer per topic; replies are not grouped by context.
- **Solution**: two owner-facing handles, thread (slug) and task (T id); a ledger thread table with an alias table so old refs keep working; replies grouped by thread block, routed with `handle: answer`.
- **Phases**: 1 ledger store and migration, 2 reply/render and persona, 3 HUD, 4 docs; Slack transport is a later task.

## Problem

- Owner goal: "since CC (claude code) is lack of thread handling, and I need to response in threads, anyway to we can add such to ccxp-agent?" and "can we have the thread handling replace our n and r, e.g. thread + task will be good enough for context tracking and discussion?" then "go".
- Replies list Running, Next and Parked by n/r/k number (`hud/scripts/ledger.sh:407`, `ledger-reply`), so ~70 unrelated Next items sit in one flat list and an answer has to cite `n57` with no topic around it.
- Persona rules for refs are spread over `agent-pairing/assets/ccxp-agent.md:151-154` (reference ids, citations); the ledger has no notion of a topic, only items.
- Done looks like: the owner cites a thread slug or a task id, answers several threads in one message, and every old n/r/k ref still resolves.

## Agreed design (quoted from the job context)

> Design agreed in chat (2026-12-02): two user-facing handles, thread (slug like kind-arm64, rc-4.8.2) and task (T id). Thread record in the ledger store: slug, title, state open|waiting-on-you|parked|closed, one open question, links (tasks, PRs, jobs, d refs), briefing file. n becomes the thread's open question; r (job numbers) stay internal (Agent descriptions, HUD, resume) but are listed under their thread; k becomes state parked; s dropped (thread block carries status); d decisions stay global, threads link them. Old n/r/k refs resolve via an alias table, never issued again. Reply grouped by thread blocks; owner routes with "handle: answer" (several per message); no prefix = thread of my last single open question, ambiguous = ask one line. Jobs carry --thread and inherit it. One-time migration seeds ~70 threads from existing Next items (group related ones). Defaults: slug handles, explicit prefix routing, Slack transport later.

## Context

- The ledger is one JSON file written only by `hud/scripts/ledger.sh` (schema 3, `LEDGER_EMPTY` at `ledger.sh:165`, normalizer `ledger-read` at `ledger.sh:175`, writer `ledger-update` at `ledger.sh:239`); `ledger.md` documents it.
- The writer rebuilds the object from a fixed shape, so a key it does not know is dropped on the next write; that is why the thread tables need a schema bump and not extra keys on schema 3.
- Persona text: `agent-pairing/assets/ccxp-agent.md` is 48481 bytes against a 48500 cap (`tests/agent_pairing.bats:253`), so phase 2 must first move reference-id prose into a doc under `agent-pairing/`.
- The persona refreshes itself after a plugin update (`agent-pairing/persona-refresh.md`, `hooks/persona-check.sh`).

## Solution

- **Phase 1 (ledger)**: schema 4 with `threads`, `aliases` and a `thread` field on running rows; `ledger.sh thread add|set|ask|answer|state|link|alias|merge|resolve|list|show|migrate` in `hud/scripts/ledger-threads.sh`; `start --thread` and `next add --thread`; `thread migrate` seeds from Next and parked items.
  - A v3 file loads unchanged; its first write keeps a `.bak` (`ledger-migrate-backup`) and adds empty tables.
  - Old refs resolve through `aliases`; `n`/`s`/`k` counters keep running, so a ref is never issued twice.
- **Phase 2 (reply and persona)**: `ledger.sh reply`/`render` print thread blocks (title, state, open question, tasks, PRs, jobs as `r<n>`, briefing url) plus an "unthreaded" block for rows without a thread; persona rules: no prefix = thread of the last single open question, ambiguous = ask one line, owner routes with `handle: answer`, `check` validates thread handles. Detail goes to `agent-pairing/threads.md`; the persona gets a few lines after trimming the ref-id prose.
- **Phase 3 (HUD)**: the WORK cells (`hud/model.ts:1296-1315`) add thread counts by state next to `parked N`; job numbers stay hidden there (owner decision 2026-11-24, `hud/model.ts:1286`) and r stays internal.
- **Phase 4 (docs and tests)**: `hud/scripts/ledger.md`, `agent-pairing/threads.md`, glossary entry, BATS per script behavior.
- **Alternatives rejected**:
  - Extra keys on schema 3: an old script drops them on its next write, losing threads silently.
  - Auto-migrate on the first write: seeds ~70 threads without the owner seeing them; an explicit `thread migrate --dry-run` then `thread migrate` keeps it reviewable.
  - Renaming n to thread everywhere at once: breaks old refs the owner has already cited; the alias table keeps them working.
  - Slack transport now: out of scope, the grouped reply is the contract it will reuse.
- **Rollout**: merge only; this job cuts no tag, release or plugin promote. After the maintainer's release and plugin update, `hooks/persona-check.sh` refreshes `<profile>/agents/ccxp-agent.md` on the next prompt (restart if behavior does not show). The ledger migrates on its first write; `thread migrate` is run by the owner or the agent on request, never by this job on the live file.
- **Rollback**: revert the PR(s). The persona refresh keeps `ccxp-agent.md.bak-*`; the schema bump keeps `ccxp-ledger.json.bak-*`. A schema-3 script refuses to write a v4 file (`ledger.sh` newer-schema guard), so restore the `.bak` when rolling back after a thread was created.

## Root cause

- Not a defect: the ledger was designed around items (n/r/k) in `ledger.sh` (first versions listed in `dev/JOURNAL/2026-10-27-ccxp-agent-ledger.md`), with no grouping concept; threads are the missing layer.
- Verified: `ledger-read` at `ledger.sh:175` builds a fixed shape, so unknown keys are dropped on write.

## Repo file references

| File | Lines | Purpose |
|---|---|---|
| `hud/scripts/ledger.sh` | `165-260`, `407-450`, `1016-1195` | schema, reader, writer, reply, check, dispatcher (it sources `ledger-threads.sh` and routes `thread` to it) |
| `hud/scripts/ledger-threads.sh` | new | thread table, aliases, migration (phase 1) |
| `hud/scripts/ledger.md` | `105-140` | file shape and migration docs |
| `agent-pairing/assets/ccxp-agent.md` | `144-171` | reply format, reference ids, ledger rules (phase 2) |
| `hud/model.ts` | `140-150`, `1286-1315` | ledger parsing and the WORK cells (phase 3) |
| `tests/ledger.bats`, `tests/ledger_threads.bats` | new/updated | BATS per behavior |

## Test plan

- [x] Unit: `tests/ledger_threads.bats` covers add/set/ask/answer/state/link/alias/merge/resolve/list/show, migration (dry-run, idempotent), `start --thread`, `next add --thread`, alias resolution.
- [x] Compatibility: `tests/ledger.bats` still passes with the schema 4 expectations; a v3 file loads unchanged and gets a `.bak` on first write.
- [x] Phase 2: reply grouped by thread blocks, `check` handle validation, persona size under the cap (`tests/agent_pairing.bats`).
- [x] Migration only ever run on a copy of a ledger, never on the owner's live file.
- [ ] Post-merge: owner tries grouped replies on the live ledger after the plugin update (open, see Closed).

## Done criteria

- [x] Thread table, alias table and subcommands exist and old refs resolve: `tests/ledger_threads.bats`.
- [x] Schema bump with a `.bak` and v3 compatibility: `tests/ledger.bats` (migration test) and `tests/ledger_threads.bats`.
- [x] Replies group by thread and persona rules ship under the size cap: `tests/agent_pairing.bats`, `agent-pairing/threads.md`.
- [x] HUD shows thread state counts: `hud/pure.test.ts`.
- [x] Docs and rollout note: `hud/scripts/ledger.md`, `agent-pairing/persona-refresh.md`.

## Closed (2026-12-03)

- All phases merged: design PR 799, phase 1 ledger store (PR 800, T20261202-792890), phase 2 replies and persona (PR 803, T20261202-367677), phase 3 HUD counts (PR 805, T20261202-597494), phase 4 docs and rollout notes (PR #807, T20261202-316220). Old n/r/k refs still resolve through the alias table; ledger schema 4 with a `.bak` on the first write; BATS per behavior (`tests/ledger_threads.bats`, `tests/agent_pairing.bats`, `tests/hud_data.bats`).
- Rollout: merge only, no tag, release or plugin promote was cut. After the owner's release and plugin update, the persona refreshes on the next prompt (restart if grouped replies do not show). Replies group by thread only once the ledger has threads, so nothing changes until then.
- Open for the owner: run `thread migrate --dry-run`, then `thread migrate`, on the live ledger (never run by this job; the migration was only exercised on scratch copies), then `thread merge` to group the ~70 seeded threads; try grouped replies and the HUD threads cell. Slack transport is a later task.
- `hud/pure.test.ts` needs the `claude-code/testing` runner (not installed in the build sandbox); the new HUD case passed under a Deno shim only.

## Skills invoked

- Driven as four sub-tasks, each through /drive with its own Skills invoked block (see T20261202-367677, T20261202-597494, T20261202-316220).
