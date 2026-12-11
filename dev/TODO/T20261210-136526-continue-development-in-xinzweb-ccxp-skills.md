---
status: In Progress
estimation: 1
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

## Decisions

- Versioning (owner, 2026-12-10: "keep the same versioning"): xinzweb/ccxp-skills continues the current version series (`ccxp-skills--v{version}` tags, `plugin.json` version) with no reset; the next release follows 6.14.0.

## Progress (2026-12-10)

- New public repo https://github.com/xinzweb/ccxp-skills created; all branches and tags pushed from a bare mirror clone (no `refs/pull/*`). Secret scan of full history: 7 pattern hits, all test fixtures.
- This PR adds the README pointer in the org repo; development stops here.
- Marketplace source on `~/.claude-home` and `~/.claude-work` switched to xinzweb/ccxp-skills (marketplace and plugin name unchanged).
- Not done (owner): archive the org repo; refresh the plugin install in live sessions.
