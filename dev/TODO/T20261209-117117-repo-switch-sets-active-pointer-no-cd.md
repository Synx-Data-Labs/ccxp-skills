---
status: In Progress
estimation: 1
source: owner request via job #1871, 2026-12-09
description: /repo switch sets an active-repo pointer for ccxp lookups instead of printing a cd line
claimed_by: cc1-50ac6891:7c416de3d8cab575
claimed_role: interactive
scheduled: 2026-12-07
---

# T20261209-117117: /repo switch re-points ccxp at another clone (no cd)

## Problem

- **Type**: feature
- Decision (repo:ccxp-skills): "/repo switch must not cd or change the dispatcher's working directory; it only re-points ccxp at another clone for backlog/queue lookups".
- Owner: "for "/repo switch" command, we don't need to run 'cd'. The idea is not changing the current working directory fo the ccxp, but to let the ccxp be able to point to the different clone to check for the backlog/queue."
- Today `repo/SKILL.md` `switch` only prints a `/cd <path>` (or `cd <path> && claude`) line for the user to type.
- Wanted: `/repo switch <name>` writes a persistent active-repo pointer (per-profile state file, mode 600) that backlog/queue consumers read.
  - Consumers to cover: HUD queue cell, `/todo` list/next, `/stage`, `/top`, `/bottom`, the ccxp-agent dispatcher (Repo context per job, Repo freshness), `/autopilot` if relevant.
  - `/repo switch` with no target, or `--clear`, resets to cwd; bare `/repo` shows the active pointer.
  - Never `cd`, never `git checkout`; read-only lookups use `git -C <path>` / `git show origin/<default>:`.
- Done: every consumer found by grep is either converted or listed as a deliberate follow-up.
