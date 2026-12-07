---
status: Done
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261103-139722, T20261124-209545]
owner: Shine
type: feature
description: Decisions that belong to one task go in that task file's design section; the global decisions log keeps only cross-task standing rules (d85)
claimed_by:
claimed_role:
---

# T20261207-302971: Task-scoped decisions live in the task file, not the global decisions log (d85)

## Problem

- **Type**: feature
- Owner decision d85 (home profile), verbatim: "Decisions that belong to one task are recorded in that task file's design section, not in the global decisions log; the log holds only cross-task standing rules."
- Today the persona's `## Decisions log` section (`agent-pairing/assets/ccxp-agent.md:105`) and `agent-pairing/decisions.md` say to record any standing choice via `decision add`; nothing separates task-scoped from standing decisions, so task choices pile up in the global log.
- Related, not duplicates:
  - T20261103-139722 built the log (`decision add/supersede/retire`); this task changes what goes into it.
  - T20261124-209545 trims the persona; keep this edit terse so it does not fight that cap.
- Done when:
  - `ccxp-agent.md` "Decisions log" says: a decision that belongs to one task goes in that task file's design section; the log holds only cross-task standing rules.
  - `agent-pairing/decisions.md` states the same rule and names the design section as the home.
  - `ledger.sh decision add` (and `supersede`) warns on stderr when the text names a `T<id>`, pointing at that task file (`dev/TODO/T<id>-*.md`); it still records (a warning, not a refusal).
  - `tests/ledger.bats` covers the warning (text with a `T<id>`, text without); `tests/agent_pairing.bats` covers the persona wording.

## Design

- Decision (this task's own, recorded here per d85): the warning is a stderr note, never a refusal; it matches the full `T<8 digits>-<6 digits>` id so prose like "T1" never triggers it.
- Persona: one bullet "Scope of the log (d85)" in `## Decisions log`; `decisions.md` gets the same rule under "Capture rules".
- Code: `decisions-task-warn` in `hud/scripts/ledger.sh`, called by `decision add` and `decision supersede` (the only ledger.sh change, 9 lines).
- Alternatives rejected: refusing to record (the owner may want a cross-task rule that cites a task); a persona-only rule (nothing would remind a job).

## Done criteria

- Persona wording: `tests/agent_pairing.bats` "Decisions log scopes the log to cross-task rules (d85)".
- decisions.md wording: same test, second half.
- Warning on add and supersede, none without a task id: `tests/ledger.bats` "decision add/supersede: warns on stderr" and "no warning when the text names no task".

## Closed (2026-12-07)

- Shipped with the persona trim in one PR (job 1827, owner request "let's /drive all 7 ccxp-skills tasks"); the claim and design PRs were skipped, the owner's chat request being the approval (decide-don't-wait).
- Skills invoked: land, address-pr; code-class change covered by the new bats tests.
