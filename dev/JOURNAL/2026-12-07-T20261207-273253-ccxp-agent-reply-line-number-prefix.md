---
status: Done
estimation: 1
owner: Shine
source: owner request in this conversation, 2026-12-07 (decision d216 in the work profile)
related: T20261202-792890
type: feature
description: ccxp-agent replies carry an L<n> line-number prefix so the owner can cite a line when replying
claimed_by:
claimed_role:
---

# T20261207-273253: ccxp-agent replies carry an L<n> line-number prefix

## Problem

- **Type**: feature
- Owner words: "for ccxp-agent response, I'd like to have a LINE number prefix, so that I can quicky provide context when I reply." (decision d216, refined by the updates below).
- Today the owner can only cite a thread slug, a task id or an old ref (`agent-pairing/threads.md`, "Routing owner answers"); there is no handle for "this line of the reply", so a short answer about one line needs a retyped quote.
- Done looks like: every ccxp-agent reply line carries an `L<n>` number from one running counter (see the second owner update), and an owner message citing `L<n>` is resolved by the dispatcher to the most recent line with that number.
- Dedup check: `dev/TODO` and `dev/JOURNAL` hold no line-numbering task; the nearest is T20261202-792890 (thread handles, Done), which this extends and must not break.
- Facts for the design (verified at 9c9dc2b):
  - The persona is `agent-pairing/assets/ccxp-agent.md` (there is no `dispatcher.md`); its `## Style` section is at line 225, and the file is 48300 bytes against a 48500 cap (`tests/agent_pairing.bats`), so the rule must live in a doc under `agent-pairing/` with only a few persona lines.
  - `ledger.sh reply` (`hud/scripts/ledger.sh:434`, `ledger-reply`) prints the reply tail, which the persona pastes verbatim; `render` goes through `ledger-render-text` (line 402).

## Owner update (quoted, 2026-12-07)

> "for the line number, i need it in a different color, orange, or gray (e.g. not disturbing my reading), and also keep it aligned, e.g. leave a 3 digits line number and right aligned"

- Interim behaviour reported for the owner's live session (nothing in this repo implements it yet): the dispatcher renders the prefix as inline code with the number right-aligned in 3 characters (number 1 as two leading spaces then 1, number 12 as one space then 12); the Claude Code terminal shows inline code in its own code colour.
- The design must confirm which colour is actually rendered (check in a real session, not from docs).
- The design must settle whether a truly gray or dim style is possible in Claude Code markdown (inline code, emphasis, ANSI escapes in pasted `ledger.sh` output); if not, state the fallback (for example the inline-code colour, or a dim bracket form) and why.
- Alignment: 3-character right-aligned field (`L` plus number fits `L  1` ... `L999`), kept stable across all replies.

## Second owner update (quoted, 2026-12-07)

> "I'd like you keep the unique line number, until it rotates, so that I can quickly reference to this line in multiple responses"

- Numbers do not restart per reply: one counter runs across replies and wraps 999 to 1; a citation resolves to the most recent line with that number.
- The design covers where the counter lives (survives compaction and restarts) and how a cited number maps back to text.

## Questions the design must settle

- **Who numbers**: `ledger.sh reply` output (pasted verbatim, so numbering would be inside it) versus the dispatcher numbering after pasting. Decide one owner of the numbers so a reply is never numbered twice, and so the `file://` lines stay clickable.
- **What counts as a line**: how numbering treats `file://` lines (own line, or attached to its item), fenced code blocks, tables and the `Ledger:` footer (suggest: number prose and list lines; skip or group the rest, justify the choice).
- **Coexistence with handles**: `L<n>` is unique until the counter rotates (about 999 lines), then reused; thread slugs, task ids and old `n`/`k`/`s` refs never rotate. Rules for a message mixing them (`kind-arm64: L3 yes`), and for an `L<n>` not in the log (ask one line, never guess).
- **Resolution and storage**: a number maps to the most recent line carrying it. Decide where the counter lives so it survives compaction and restarts (for example a `ledger.sh` ref counter like `n`/`k`/`s`, with `ref next l` or a block reserved per reply) and where the text lives (for example a rolling log of the last 999 lines, written by `ledger.sh`).
- **Other owner-facing text**: bus replies and job reports the dispatcher relays ("When results arrive") follow the same rule; define the numbering when one turn has several of them (one continuous run of the same counter).

## Scope

- Docs and persona plus, if the design picks it, a `ledger.sh reply` flag or mode and its BATS tests; a persona change ships through the usual refresh (`agent-pairing/persona-refresh.md`).
- Not in scope: Slack transport, HUD changes, renumbering old refs.
- The MAJOR/MINOR/PATCH call is made at release time per `dev/guidelines.md`; a new optional reply behavior is MINOR-level unless it breaks an existing `reply` consumer.

## Third owner update (quoted, 2026-12-07)

> "counter stored in the ledger. If restart happened, and session lost its context, then line number will also restarted. we fall back to the threads persisted. The LINE number only relative in interactive session to find related context."

Format settled: inline code, right-aligned 3 digits, one counter across replies, wraps 999 to 1.

## Fourth owner update (quoted, 2026-12-07)

> "well, the line number seems like got some trouble when dealing with bullet lists? please fix those in the ccxp-agent."

Rule adopted: every rendered line carries its own number; no nested bullet lists under a numbered line; each list item becomes its own numbered line; tables and code blocks are avoided in numbered replies, or each row gets a number.

## Design

- Decision (this task's own, d85): the dispatcher numbers, once. Prose lines use prefixes from `line-counter.sh reserve <n>`; the `ledger.sh reply` tail is piped through `line-counter.sh number`, which flattens bullets, drops table separators and fence lines and numbers each remaining line. See `agent-pairing/line-numbers.md`.
- The counter is `ccxp-line-counter` beside the ledger (mode 600, lock dir), not a ledger.sh ref counter: `ledger.sh` internals belong to another job. Deviation from "stored in the ledger" is the file location only; it survives restarts like the ledger.
- Resolution: the text behind a number is the conversation; after a context loss the dispatcher falls back to threads and asks one line (owner decision above).
- Colour: inline code only; markdown has no dim style, so no ANSI. The rendered colour still needs a look in a real session (unverified here, no TTY).
- Alternatives rejected: a rolling text log of 999 lines (the owner said the number is only relative to the interactive session); numbering inside `ledger.sh reply` (a second numbering owner, ledger internals).

## Done criteria

- Format, wrap and one counter: `tests/line_counter.bats` "reserve prints...", "wraps 999 to 1".
- Bullets, tables, fences, `file://` lines: `tests/line_counter.bats` "number: ..." tests (the fourth owner update).
- Persona rule: `tests/agent_pairing.bats` "Style has the reply line-number rule".

## Closed (2026-12-07)

- Shipped with T20261207-340210 (job 1827). Unverified: the colour in a live terminal and the dispatcher actually following the rule; both appear at the owner's next session after the persona refresh and a restart.
- Skills invoked: land, address-pr.
