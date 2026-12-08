---
status: Open
estimation: 1
type: spike
source: follow-up of T20261207-306853 (dev/docs/2026-12-08-ccxp-best-practice-research.md), 2026-12-08
related: T20261207-306853, E2
---

# T20261207-406741: Spike: ledger and HUD job state from claude agents --json

## Problem

- **Type**: spike
- Claude Code's `claude agents --json` is the supported read of background session state (agent view docs); ccxp keeps its own job rows in `hud/scripts/ledger.sh`.
- Question: which ledger fields can come from `claude agents --json` (state, name, id) and which must stay (task id, thread, owner question)?
- Also compare `job-launch.sh` and `job-status.sh` against native `claude --bg --name --agent`.
- Source report: `dev/docs/2026-12-08-ccxp-best-practice-research.md` (check the cited page again first; several features are research previews).
- Done looks like: a short written result (keep, adopt or drop) with a test or demo, and a follow-up implementation task if adopted.
