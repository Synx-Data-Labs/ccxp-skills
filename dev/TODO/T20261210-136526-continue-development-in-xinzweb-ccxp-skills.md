---
status: In Progress
estimation: 1
needs: [owner-decision]
source: owner decision via home-profile session, 2026-12-10
related: T20261210-120922
owner: xinzweb
type: chore
description: Copy this public repo with history to xinzweb/ccxp-skills and continue development there
claimed_by: cc1-50ac6891:7a98053e755e593b
claimed_role: interactive
scheduled: 2026-12-07
---

# T20261210-136526: Continue ccxp-skills development in new public repo xinzweb/ccxp-skills

## Problem

- **Type**: chore
- Owner decision: "this is a public repo. I don't need to transfer. I can just stop development at the synx org and continue development on my own xinzweb repo."
- Cross-reference: the home-profile record is T20261210-120922 in the owner's personal pointer repo; the work session does the actual work.
- No repo transfer. Copy Synx-Data-Labs/ccxp-skills with full git history into a new public repo xinzweb/ccxp-skills.
- Stop development in Synx-Data-Labs/ccxp-skills; leave a pointer/archive note (README) there.
- Switch the Claude Code plugin marketplace source on both owner profiles (`~/.claude-home` and `~/.claude-work`) to the new repo.
- Done looks like: new repo live with full history, org repo carries the pointer note, both profiles install the plugin from the new source.

## Owner-gated steps

- Creating the new public repo xinzweb/ccxp-skills.
- Archiving / README change on the org repo.
- Switching the marketplace source on each profile.

## Open questions

- Versioning continuity: keep the current plugin version and the `ccxp-skills--v{version}` tag series, or restart? Owner to decide; not decided here.
