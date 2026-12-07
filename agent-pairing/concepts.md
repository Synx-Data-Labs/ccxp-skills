# Concepts and the distill pipeline (one page)

Why this exists: the ccxp-agent workflow grew many named things. This page lists them once, says where each lives, and shows how a rule moves from the owner's words to code. Epics: [E2](../dev/EPICS/E2-persona-to-skills.md) (persona to skills to scripts), [E4](../dev/EPICS/E4-decisions-to-code.md) (decisions to code).

## The distill pipeline

- Owner's words become a **decision** (`ledger.sh decision add`, `decisions.md`); a decision is the cheapest form and can say anything.
- A decision that the dispatcher must apply on every turn becomes **persona** text (`assets/ccxp-agent.md`); the persona is loaded in every session, so it has a byte cap (48500) and keeps only routing and standing rules.
- A procedure with steps moves to a **skill** (`<skill>/SKILL.md`) or to a doc beside the persona (`agent-pairing/*.md`); the persona keeps a 2 to 4 line pointer.
- Anything deterministic moves to a **script** (`scripts/*.sh`, tested by `tests/*.bats`); the skill or doc keeps only what the script cannot decide.
- When a script, lint or hook enforces the decision, record it (`decision enforce <ref> <path or PR>`); `/retro` Phase 4f (`retro/scripts/persona-review.sh`) proposes the move and retires the decision once the target is merged.
- Direction is one way, down: decision, persona, skill, script. Never copy a rule back up; link to it.

## Where a new rule goes

| The rule is about | It goes in |
|---|---|
| one task only | that task file's design section (d85); never the decisions log |
| one repo | a decision with `--scope repo:<name>`, or the repo's own `CLAUDE.md` or guidelines |
| every session, owner-wide | a decision; persona only when the dispatcher must apply it on every turn |
| a procedure with steps | a skill, or an `agent-pairing/*.md` doc, plus a persona pointer |
| something a machine can check | a script, lint or hook; persona and skill only link to it |

## The pool (what each concept is)

| Concept | One line | Lives in |
|---|---|---|
| Decision | owner's standing choice, `d<n>`, stored with the owner's quote | `ccxp-decisions.json` (profile dir), `decisions.md` |
| Persona | the dispatcher's always-loaded instructions | `agent-pairing/assets/ccxp-agent.md` |
| Skill | on-demand procedure, invoked by name | `<skill>/SKILL.md`, shared helpers in `_*/` |
| Script | tested bash or Python a skill or the persona calls | `<skill>/scripts/`, `tests/*.bats` |
| Rule | a standing instruction loaded by Claude Code | `CLAUDE.md`, `dev/guidelines.md`, `~/.claude/rules/*.md` |
| Routine | a named job run on a schedule by the persona's wake | `routines.default.yml`, `dev/.routines.yml`, `rituals.md` |
| Ledger | job rows, Next and Parked items, one file per profile | `hud/scripts/ledger.sh`, `ccxp-ledger.json` |
| Thread | an owner-facing topic handle with one open question | ledger, `threads.md` |
| Term | owner's acronym and its expansions (`wtf.json`) | `terms.md`, `scripts/terms.sh` |
| Authorization list | which outward actions need no consent | `ccxp-authz.json`, `ledger.sh authz` |
| Task | one unit of work and its design | `dev/TODO/T<id>-*.md`, [lifecycle](../lifecycle.md) |
| Memory | Claude's own auto-notes; never a source of rules | profile `memory/` |

## Merge or retire to keep the pool small (KISS)

- **Rule and decision overlap**: a decision that is enforced in code or already in a skill is a retire candidate; `retire-enforced` does it. Keep the log for what only the owner's words hold.
- **Task-scoped decisions** stop entering the log (T20261207-302971): they live in the task design, so the log shrinks to cross-task rules.
- **Routines and rituals**: one concept. `ritual-due.sh` is the legacy path behind `routine-due.sh`; retire it once installs have refreshed.
- **Terms and glossary**: `wtf.json` (personal) and `.claude/rules/glossary.md` (repo) are one lookup in layers; do not add a third list.
- **Threads and old refs** (`n`, `k`, `s`, `r`): handles are thread slugs and task ids only; the old refs resolve through an alias table and need no new use.
- **Memory** holds no rules: a lasting rule is a decision, a doc or a script, then the memory line goes.
- **Persona sections that restate a doc** (alerts, idle wake, terms, detached jobs, decisions): shrink to the pointer.

## Checks

- Persona size and key rules: `tests/agent_pairing.bats`; size by section: `retro/scripts/persona-review.sh size`.
- A persona change reaches a running session only after the automatic refresh and a restart (`persona-refresh.md`).
