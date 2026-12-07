---
status: Design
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

## TLDR

- **Type**: feature
- **Problem**: the HUD `bus` cell draws only while notes are unread, so a session with the bus on shows nothing: no setup, no name, no sent or received counts.
- **Solution**: a new read-only `_bus/bus.sh info --json` subcommand (setup, name, owner, name clash, sent/received counts in a 14-day window, other agents) feeds a richer `bus` cell; today's unread wording stays as its narrow form.
- **Counts only**: the HUD and `info` never output note text; a bats test plants a sentinel body and greps the output for it.

## Problem evidence

- The `bus` cell is `null` unless `status --json` finds unread notes: `hud/scripts/hud-bus.sh:17` (`[ "$n" -ge 1 ] || printf 'null'`), drawn by `busVariants` (`hud/model.ts:981`). Evidence: `tests/hud_bus.bats` ("read, none, off and a missing script give null") pins exactly that.
- The owner cannot tell from the HUD whether the bus is set up for this profile, what this session is called, whether it is the live receiver, or whether anything was ever sent or received.
- The registry is keyed by name (`bus_claim`, `_bus/bus.sh:192`), so two profiles with one name (real case: `.claude-personal` renamed to "work" next to `.claude-work`) share one entry and one inbox; `send --to work` is ambiguous and nothing says so.

## Context

- Existing pieces: `bus_cmd_status` (`_bus/bus.sh:531`, lock-free, prints only when unread), `hud-bus-json` (`hud/scripts/hud-bus.sh:11`), the `bus` field in `hud/scripts/hud-data.sh:140`, `parseHelper` (`hud/model.ts:243`), `busVariants` (`hud/model.ts:981`), the SESSION row of `/hud details` (`hud/model.ts:1280`), `/hud help bus` (`hud/HELP.md:89`), "Bus cell" (`hud/README.md:214`).
- Data on disk (spec `dev/docs/cross-account-bus-spec.md`): `inbox/<to>.jsonl` and `archive/<to>-YYYYMMDD[-n].jsonl`, one JSON note per line with `from`, `to`, `time`, `id`, `text`; `agents.json` entries `{label, last_seen, pid, session, registered_at}`. A sent note exists only in the recipient's file, so "sent" means notes with `from == me` across all inboxes and archives.
- Retention: `bus_retention` (14 days default, `config.json` `retention_days`) is the window; older archives are pruned anyway.

## Solution

- **`bus.sh info [--json]`** (new, read-only, lock-free, writes nothing beyond the one-time `fs.ok` stamp `bus_unsafe` already makes; silent exit 0 when not configured, `bus_unsafe` or no `jq`, like the hooks). JSON: `{"setup":true,"name","label","profile","owner","clash","unread","from","sent","received","window_days","others":[{"name","seen"}]}`.
  - `profile` is the profile folder's base name only (no absolute path).
  - `owner`: `me` (registry entry live and its `session` equals `CCXP_BUS_SESSION`), `other` (entry live and it records a `profile_id` other than mine: a different profile holds the name), `live` (entry live, same or unrecorded profile, session id differs: could be this session after `/clear` or a second session in the profile; `bus_claim` cannot tell either, `_bus/bus.sh:197`), `none` (no entry, or its session is dead), `unknown` (no session id given). An entry registered as `pid:<n>` (hook without a session id) reads `live`.
  - `clash`: `true` only when the registry entry for my name records a `profile_id` other than mine; `null` (unknown) when the entry has no `profile_id` (older version); shown whatever `owner` is (a dead holder still shares the name: `clash: true` with `owner: none` draws the clash form), never derived from `owner` alone, since a second session in the same profile is not a clash. `bus_claim` (`_bus/bus.sh:192`) gains one field, `profile_id` (8 hex digits of the `cksum` of the full profile path) (`cksum` is POSIX, identical on macOS and Linux) (never emitted; the base name alone would miss `~/a/.claude` vs `~/b/.claude`), in the entry it already writes under its lock.
  - `sent`/`received`: one `jq` pass over `inbox/*.jsonl` and the archives whose file date is inside the window, selecting `.from`, `.to`, `.time`, `.id` only (`.text` is never emitted), deduped by id, `.time >= now - window`. `received` counts notes to me (unread included); `sent` counts notes from me (under a clash both counts mix the two profiles' notes, they share the name; the HUD hides the counts while `clash` is true). Every inbox is read, plus at most 20 archives inside the window (newest first), each through `tail -c ${BUS_INFO_MAX_BYTES:-1572864}` and only if `-f` and not a symlink (a FIFO would block a render); the cut first line is dropped by `try fromjson catch empty`. `truncated: true` is emitted when a file hit the byte cap or archives were left out, and the HUD then draws the counts with a `~` (`↑~3 ↓~5`). Only `bus_unsafe` for my own files runs; other inboxes are read for counts only, never emitted. `others[].name` passes the name regex inside `info`.
  - `others`: registry names other than mine with `last_seen`, at most 8, newest first.
- **`hud-bus.sh`** runs `info --json` (the `session_id` hud-data already reads is passed as `CCXP_BUS_SESSION`), validates every field (name regex, whole counts, enum owner, ISO time, `label` limited to `[A-Za-z0-9 ._-]{1,40}` so no terminal escapes reach the band) and prints the object; `null` when disabled, no script, not set up or any failure. It always runs the cheap `status --json` live for `unread`/`from` (so the unread cell clears at once after a read) and caches only the `info` part for 15 seconds under `CCXP_HUD_CACHE_DIR`, keyed by profile folder and session id (`owner` depends on it; `0` disables), so the `jq` pass runs at most every 15 s. An older plugin copy without `info` yields `null`: no cell, never an error.
- **`Bus` type and `busVariants`** grow the fields. The cell reads (names are examples):
  - idle: `bus work · ↑3 ↓5`, narrowing to `bus work`;
  - unread (warning colour): `bus work · 2 from home · ↑3 ↓5`, then today's `bus 2 · home`, then `bus 2`;
  - another profile holds the name (`owner: other`, clash): `bus work · name shared` (warning colour), narrowing to `bus work ⚠`;
  - `owner: live` shows only in details (`registered session differs`), never as a band warning.
  - Details row (SESSION): `bus work (label home-box) · live receiver · sent 3 · received 5, 1 unread, last 14 days · others: home seen 3h ago`; a clash adds `name "work" is also used by another profile: send --to work is ambiguous`.
- Not set up: the cell is hidden (helper `null`), details shows nothing. Docs: `hud/HELP.md`, `hud/README.md` "Bus cell", the `_bus/bus.sh` header usage, the spec's command list.
- **Alternatives rejected**:
  - The HUD parsing mailbox files itself: duplicates the format and safety checks and touches note files directly; one `bus.sh` subcommand keeps one reader.
  - Growing `status --json`: it prints nothing when nothing is unread and `tests/hud_bus.bats` pins that exact shape for the cell; a new subcommand leaves it untouched.
  - A persisted sent/received counter in the registry: needs a lock on every send and drifts after pruning; a bounded recount is lock-free and always matches the files.
  - Detecting a clash by scanning sibling profile dirs: depends on a `~/.claude*` naming convention and reads other accounts' files; the registry-recorded profile is enough.
- Known limits: a second session in the same profile reads `live`, not `other`, because it cannot be told from `/clear`; once the other profile's session is gone and mine claims the name, the entry records my profile and the clash is no longer visible.

## Test plan

- [ ] `tests/bus.bats`: `info --json` fields for a fresh profile, after sends both ways, after a delivery (unread drops, received stays), archives inside and outside the window, `retention_days` override; not configured and unsafe bus print nothing.
- [ ] `tests/bus.bats`: name clash (two profile folders in different parents, both named `work`: one registers, the other asks; the refused claim writes nothing, `info` compares the holder's recorded `profile_id` with its own) gives `clash: true` and `owner: other` (and `clash: true` with `owner: none` once the holder is dead); a truncated read sets `truncated: true`; a second session in the SAME profile gives `owner: live`, `clash: false`.
- [ ] `tests/bus.bats`: planted sentinel text never appears in `info` output; after one warm-up call (`bus_unsafe` stamps `fs.ok` once, `_bus/bus.sh:139`) `info` writes no file and takes no lock (file listing before and after).
- [ ] `tests/hud_bus.bats`: helper passes the object through, drops hostile values (bad name, negative or huge counts, bad owner), `null` when off, old plugin copy, not set up.
- [ ] `hud/pure.test.ts` and `tests/hud_model_refs.bats`: `busVariants` idle, unread (old narrow forms intact), other, clash, details row; `parseHelper` hostile input.
- [ ] CI: `bats tests/`, Markdown Lint, lint-tasks, skill-quality all green; timing budget: uncached `info` under 150 ms on a 1 MiB inbox plus 20 archives, measured and recorded in the PR.

## Done criteria

- [ ] `bus.sh info --json` returns the fields above: `tests/bus.bats` info cases.
- [ ] A name clash is flagged: `tests/bus.bats` clash case and `tests/hud_bus.bats`.
- [ ] No note text reaches the output: `tests/bus.bats` sentinel case, `tests/hud_bus.bats`.
- [ ] Not set up or unsafe bus shows nothing: `tests/hud_bus.bats` null cases.
- [ ] The unread cell keeps its old narrow forms: `hud/pure.test.ts` busVariants cases.
- [ ] Docs updated: `hud/HELP.md`, `hud/README.md`, `_bus/bus.sh` header (`tests/hud_help.bats`).

## Root cause

- The cell was built for one job, "a note is waiting" (T20261123-244661), so the helper returns `null` for anything but unread (`hud/scripts/hud-bus.sh:17`) and `bus_cmd_status` prints nothing when `n` is 0 (`_bus/bus.sh:544`). Deliberate then (keep the band quiet), insufficient now: no state is visible. The registry never recorded which profile holds a name (`_bus/bus.sh:192`), so a clash cannot be seen.

## Repo file references

| File | Lines | Purpose |
|---|---|---|
| `_bus/bus.sh` | 192-235, 531-553 | `bus_claim` (add `profile`), new `bus_cmd_info`, header usage |
| `hud/scripts/hud-bus.sh` | 11-21 | run `info --json`, validate, session id |
| `hud/scripts/hud-data.sh` | 35, 140-143 | pass session id; doc line for the `bus` object |
| `hud/model.ts` | 243-249, 977-985, 1280 | `parseHelper`, `busVariants`, details row |
| `types/index.d.ts` | 204 | `Bus` type |
| `hud/HELP.md`, `hud/README.md` | 89-91, 214-218 | user docs |
| `tests/bus.bats`, `tests/hud_bus.bats`, `hud/pure.test.ts` | | coverage |

## Closed

- Pending.

## Skills invoked

- Pending (filled at close).
