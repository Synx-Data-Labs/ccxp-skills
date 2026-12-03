---
status: In Progress
estimation: 1
source: split from T20261202-792890 (phase of the thread-handling design), 2026-12-02
related: T20261202-792890
description: Thread handling phase 2: replies grouped by thread and persona rules
claimed_by: cc1-50ac6891:d63e471e8084db92
claimed_role: interactive
scheduled: 2026-11-30
---

# T20261202-367677: Thread handling phase 2: replies grouped by thread and persona rules

## Problem

- **Type**: feature
- Phase 2 of T20261202-792890 (design and rollout/rollback live there); phase 1 (ledger thread table, aliases, `thread` subcommands, migration) shipped in PR 800.
- `ledger.sh reply` and `render` print thread blocks (title, state, open question, tasks, PRs, jobs as `r<n>`, briefing url) plus an unthreaded block; `check` validates thread handles and still accepts old n/r/k refs.
- Persona rules in `agent-pairing/assets/ccxp-agent.md`: no prefix means the thread of the last single open question, ambiguous means ask one line, `handle: answer` routing (several per message).
- The persona is 48481 bytes against a 48500 cap (`tests/agent_pairing.bats:253`): first move the reference-id prose to `agent-pairing/threads.md`, then add a few lines.
- Done: BATS for grouped reply and `check`, persona under the cap, `persona-refresh.md` rollout note updated.
