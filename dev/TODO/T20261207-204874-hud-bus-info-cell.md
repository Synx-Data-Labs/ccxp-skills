---
status: In Progress
estimation: 1
type: feature
source: owner request, 2026-12-07
owner: Shine
related: T20261123-244661, T20261122-234265, T20261124-153489, T20261124-502781
description: HUD bus cell shows the bus setup, this session's agent name, ownership, sent/received counts and other agents
claimed_by: cc1-50ac6891:f12c79743e82eaf5
claimed_role: interactive
scheduled: 2026-12-07
---

# T20261207-204874: HUD bus info: setup, session name, sent and received counts

## Problem

- **Type**: feature
- Owner: "add new feature in ccxp-hud to include /bus information, e.g. the current /bus setup, what's the name of this session, and how many messages send and received?"
- Today the HUD `bus` cell (`busVariants` in `hud/model.ts`, data from `hud/scripts/hud-bus.sh` via `_bus/bus.sh status --json`) draws only while notes are unread (`bus 2 · home`). A session with the bus on and nothing waiting shows nothing, so the user cannot tell from the HUD whether the bus is set up, what this session is called, or whether it ever sent or received anything.
- Done looks like: a bus cell (and a details row) that answers those questions, read-only, hidden or compact when the bus is not set up.

## What the cell should show

- **Setup**: whether the bus is configured for this profile (`_bus/bus.sh`, `<profile>/ccxp-bus/config.json`, `~/.ccxp/bus/agents.json`).
- **Identity**: this session's agent name, plus the label when it differs.
- **Ownership**: whether this session is the live bus owner for the profile (one live session per profile), so a second session on the same profile is visibly not the receiver.
- **Counts**: messages sent and received, plus the unread count that `bus.sh status` already prints.
  - Define the window in the design, e.g. the last 14 days (the default retention, `prune --days`), counted from inbox and archive.
- **Other agents**: registered agents with last-seen, shown in details only.

## Cases to cover in the design

- **Name clash**: two profiles registered under the same name. Real case: `.claude-personal` was renamed to "work" while `.claude-work` is also "work". The HUD flags the clash, since `send --to work` is then ambiguous.
- **Not set up**: no `config.json` or no `agents.json` entry: cell hidden (or one compact `bus off` in details), never an error.
- **Unsafe bus folder** (`bus_unsafe`) or no `jq`: stay silent, as the hooks do.

## Constraints

- Read-only: the HUD never sends, never reads note text; counts and metadata only (name, label, last-seen, ids), no note bodies.
- No lock taken on the hot path; one extra `bus.sh` subcommand (for example `status --json` growing fields) rather than the HUD parsing mailbox files itself.
- Keep the existing unread cell behaviour as the narrow variant: `hud/model.ts` `busVariants`, `hud/HELP.md` (`/hud help bus`), `hud/README.md` "Bus cell", `tests/hud_bus.bats`, `hud/pure.test.ts`.

## Related

- T20261123-244661 (journal): the current unread-only HUD bus cell and notice.
- T20261122-234265 (journal): the cross-account bus build, spec in `dev/docs/cross-account-bus-spec.md`.
- T20261124-153489: sectioned `/hud details` layout (the SESSION section is where the full bus row lives).
- T20261124-502781: `busVariants` restore guard (`tests/hud_model_refs.bats`) must keep passing.
