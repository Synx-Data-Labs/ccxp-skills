---
status: Open
estimation: 1
type: spike
source: follow-up of T20261207-306853 (dev/docs/2026-12-08-ccxp-best-practice-research.md), 2026-12-08
related: T20261207-306853
---

# T20261207-281855: Spike: bus transport on Claude Code channels or cross-session messaging

## Problem

- **Type**: spike
- The bus (`dev/docs/cross-account-bus-spec.md`) moves notes between profiles on one machine. Claude Code channels push events into a running session; cross-session messaging is listed among parallelism tools.
- Question: do either cover one machine, two profiles, with delivery to an idle session? Both are previews; A2A is judged too heavy.
- Source report: `dev/docs/2026-12-08-ccxp-best-practice-research.md` (check the cited page again first; several features are research previews).
- Done looks like: a short written result (keep, adopt or drop) with a test or demo, and a follow-up implementation task if adopted.
