---
status: Open
estimation: 1
type: feature
source: follow-up of T20261207-306853 (dev/docs/2026-12-08-ccxp-best-practice-research.md), 2026-12-08
related: T20261207-306853
---

# T20261207-514966: CI auto-RCA: scope and cost caps, evidence rule

## Problem

- **Type**: feature
- GitHub Agentic Workflows' CI Doctor and community write-ups advise limiting scope to a few failure types, capping cost per failure and requiring evidence (log lines) before an action.
- Compare with the persona's CI failure response and `/rca`; add a per-run cap and an evidence line if missing.
- Source report: `dev/docs/2026-12-08-ccxp-best-practice-research.md` (check the cited page again first; several features are research previews).
- Done looks like: a short written result (keep, adopt or drop) with a test or demo, and a follow-up implementation task if adopted.
