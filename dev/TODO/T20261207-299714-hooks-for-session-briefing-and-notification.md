---
status: Open
estimation: 1
type: spike
source: follow-up of T20261207-306853 (dev/docs/2026-12-08-ccxp-best-practice-research.md), 2026-12-08
related: T20261207-306853, E2
---

# T20261207-299714: Spike: SessionStart and Notification hooks replace persona prose

## Problem

- **Type**: spike
- Persona sections for resume-on-start, repo freshness, alerts and results hold reactive rules a hook can run: `SessionStart` `additionalContext` for briefings and resume, `Notification` (`agent_completed`, `agent_needs_input`) for job events.
- Question: which persona sections can become hook scripts with tests, and by how many bytes does the persona shrink?
- Source report: `dev/docs/2026-12-08-ccxp-best-practice-research.md` (check the cited page again first; several features are research previews).
- Done looks like: a short written result (keep, adopt or drop) with a test or demo, and a follow-up implementation task if adopted.
