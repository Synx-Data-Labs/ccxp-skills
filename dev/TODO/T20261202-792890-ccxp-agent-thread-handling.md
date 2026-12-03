---
status: Open
estimation: 1
source: this conversation, 2026-12-02
description: Threads (slug) plus tasks (T id) replace n/r refs for the owner in ccxp-agent replies, ledger and HUD
---

# T20261202-792890: Add thread handling to ccxp-agent (thread + task replace n and r)

> `/Users/xlj/.claude-work/plugins/cache/ccxp-skills/ccxp-skills/6.11.0` = skills root; paths below are repo-relative.

## Problem

- **Type**: feature
- Owner goal: "since CC (claude code) is lack of thread handling, and I need to response in threads, anyway to we can add such to ccxp-agent?" and "can we have the thread handling replace our n and r, e.g. thread + task will be good enough for context tracking and discussion?" then "go".
- Today the owner juggles n (Next), r (job), k (parked) and s refs; replies are not grouped by topic, so answering in context is hard.
- Done: the owner tracks context with two handles, thread (slug) and task (T id), and answers per thread in one message.

## Agreed design (quoted from the job context)

> Design agreed in chat (2026-12-02): two user-facing handles, thread (slug like kind-arm64, rc-4.8.2) and task (T id). Thread record in the ledger store: slug, title, state open|waiting-on-you|parked|closed, one open question, links (tasks, PRs, jobs, d refs), briefing file. n becomes the thread's open question; r (job numbers) stay internal (Agent descriptions, HUD, resume) but are listed under their thread; k becomes state parked; s dropped (thread block carries status); d decisions stay global, threads link them. Old n/r/k refs resolve via an alias table, never issued again. Reply grouped by thread blocks; owner routes with "handle: answer" (several per message); no prefix = thread of my last single open question, ambiguous = ask one line. Jobs carry --thread and inherit it. One-time migration seeds ~70 threads from existing Next items (group related ones). Defaults: slug handles, explicit prefix routing, Slack transport later.

## Phases

- **1. Ledger**: thread table, `thread` subcommands, alias table, schema bump with migration seeding threads from Next items (`hud/scripts/ledger.sh`, `hud/scripts/ledger.md`).
  - Old ledgers load unchanged; the bump keeps a `.bak`; migration tested on a copy only.
  - Jobs take `--thread` and inherit it.
- **2. Reply and persona**: `ledger.sh reply`/`render` group by thread block; persona rules in `agent-pairing/assets/ccxp-agent.md`.
  - Routing: `handle: answer`; no prefix means the thread of the last single open question; ambiguous means ask one line.
  - Persona stays under the 48500-byte cap; detail goes to a doc under `agent-pairing/`.
- **3. HUD**: show threads (state, open question) in `hud/`; r stays internal.
- **4. Docs and tests**: BATS test per new behavior (`tests/`), docs, glossary.
- **Out of scope**: Slack transport (later task).

## Constraints

- Backward compatible: existing n/r/k refs keep working through the alias table; running ledgers load unchanged.
- Never edit the owner's live ledger or decisions files; test on copies.

## Rollout and rollback

- **Rollout**: merge only; this job cuts no tag, release or plugin promote. After the maintainer's later release and plugin update, `hooks/persona-check.sh` refreshes `<profile>/agents/ccxp-agent.md` on the next prompt (restart if behavior does not show). The ledger migrates on its first write.
- **Rollback**: revert the PR(s). The persona refresh keeps `ccxp-agent.md.bak-*`; the ledger schema bump keeps `ccxp-ledger.json.bak-*`. Old scripts refuse a newer schema (read-only), so restore the `.bak` when rolling back after migration.
