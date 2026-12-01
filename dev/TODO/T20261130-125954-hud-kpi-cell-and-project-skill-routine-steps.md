---
status: Open
estimation: 1
type: feature
source: owner request via the synxdb-build-pipeline session, 2026-12-01 (T20261130-193000 in Synx-Data-Labs/synxdb-build-pipeline; d193, d194)
related: T20261114-267875
---

# T20261130-125954: HUD KPI cell from the ops KPI JSON, and routine steps that call repo skills

## Problem

- **Type**: feature
- Owner (2026-12-01): "Let's enable routines, we need those to start tracking our standing KPIs." The standing KPIs (nightly CI, support queue) are now computed by the `nightly-health` and `support-queue` routines of synxdb-build-pipeline, but nothing shows them in the HUD.
- The routines write a KPI JSON file at `${CLAUDE_CONFIG_DIR:-$HOME/.claude}/ccxp-kpi/synxdb-build-pipeline.json` (definitions: `dev/ops-kpis.md` in synxdb-build-pipeline; wall-clock, 24x7). Fields used by the cell: `ci.green_of_7`, `support.backlog`, `support.ttfr.p90_hours`, `support.ttr.median_hours`, `generated_at`.
- Wanted: one compact HUD cell reading that file, for example `CI 6/7 · SUP 4 open · TTFR 1.2d · TTR 5d`:
  - durations in days when 24 h or more, hours below;
  - mark a value that misses its confirmed target (TTFR p90 within 24 h) or an interim target (6 of 7 green);
  - the cell is absent when the file is missing or older than 2 days, and never blocks the HUD render.
- Second item, same task: `routine-due.sh check` resolves only plugin skills (`agent-pairing/scripts/routine-config.py`, `skill_exists`), so a routine step that calls a repo skill (`.claude/skills/<name>/SKILL.md`) is dropped as "unknown skill". synxdb-build-pipeline works around it with a prefixed name (`/project:ops-kpi`). Make `skill_exists` also accept a repo skill found under the working repo's `.claude/skills/`, then the workaround can go.
- Done looks like: the cell renders from a sample KPI JSON in a test; the missing and stale file cases are covered; `check` accepts a routine step naming a repo skill; documented in `hud/HELP.md` and `agent-pairing/rituals.md`.
