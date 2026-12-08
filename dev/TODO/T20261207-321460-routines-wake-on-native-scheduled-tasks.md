---
status: Open
estimation: 1
type: spike
source: follow-up of T20261207-306853 (dev/docs/2026-12-08-ccxp-best-practice-research.md), 2026-12-08
related: T20261207-306853, E2
---

# T20261207-321460: Spike: routine wake on native scheduled tasks

## Problem

- **Type**: spike
- Routines (`routines.default.yml`, `routine-due.sh`) run when the persona wakes. Claude Code has cloud routines, desktop scheduled tasks and session `/loop`.
- Question: can a native scheduled task start each routine, so the persona wake and `routine-due.sh` go away? Check machine-needs (local repos, profile dir), plan limits and the preview status.
- Source report: `dev/docs/2026-12-08-ccxp-best-practice-research.md` (check the cited page again first; several features are research previews).
- Done looks like: a short written result (keep, adopt or drop) with a test or demo, and a follow-up implementation task if adopted.
