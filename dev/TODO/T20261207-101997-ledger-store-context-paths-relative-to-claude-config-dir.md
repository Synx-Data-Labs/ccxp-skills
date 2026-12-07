---
status: In Progress
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261002-303999]
owner: Shine
type: bug
description: ledger.sh stores absolute context/prompt paths; a profile rename left 147 rows on a retired symlink; store them relative to CLAUDE_CONFIG_DIR or resolve through it (d82)
claimed_by: cc1-50ac6891:273bd46e5083057a
claimed_role: interactive
scheduled: 2026-12-07
---

# T20261207-101997: Ledger stores context/prompt paths relative to `$CLAUDE_CONFIG_DIR`, old absolute rows stay readable (d82)

## Problem

- **Type**: bug
- Owner decision d82 (home profile), verbatim: "Never hardcode a Claude profile path such as ~/.claude-personal in scripts, skills or docs; use $CLAUDE_CONFIG_DIR".
- `hud/scripts/ledger.sh` stores the context and prompt paths as absolute paths (`--context` must be absolute, `ledger.sh:295-298`). After a profile rename, 147 rows pointed at a retired symlink and their context links broke.
- Extends, does not duplicate, T20261002-303999 (honor `$CLAUDE_CONFIG_DIR` in scripts): that task covers hardcoded `~/.claude` sites in `_session/` and `memory-to-skill`; this one covers the ledger's stored paths. Add it as `related:` there when the work starts.
- Design choice for the task:
  - Store a path that starts under `$CLAUDE_CONFIG_DIR` as relative to it (marked, e.g. a `${CLAUDE_CONFIG_DIR}/` prefix) and resolve on read; paths outside it stay absolute; or
  - keep absolute storage and resolve through `$CLAUDE_CONFIG_DIR` when the stored target is missing.
- Done when:
  - new rows (`start`, `next add`, `park`, `thread`, `context set`, decisions) written from a profile dir survive a rename of that profile dir;
  - old absolute rows still read and render (no migration required; optional one-shot rewrite);
  - `tests/ledger.bats` covers both forms, including a renamed config dir;
  - `hud/scripts/ledger.md` documents the stored form.
