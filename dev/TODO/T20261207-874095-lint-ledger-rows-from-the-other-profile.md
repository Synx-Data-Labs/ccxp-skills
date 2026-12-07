---
status: Open
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261207-340210, T20261207-241271]
owner: Shine
type: feature
description: A lint (ledger.sh check) flags ledger rows, threads and decisions whose repo belongs to the other Claude profile
---

# T20261207-874095: Lint ledger rows, threads and decisions whose repo belongs to the other profile (home/work mix-ups, part b)

## Problem

- **Type**: feature
- Part (b) of the home/work mix-up request; (a) is T20261207-340210 (prevent at dispatch), (c) is T20261207-241271. This one detects what already slipped through.
- Needs a repo-to-profile mapping (same resolver as T20261207-340210: direnv `.envrc` or `CCX_DRY_RUN=1 ccx`); share the resolver rather than writing a second one.
- Note: `ledger.sh check <replyfile|->` already exists (`hud/scripts/ledger.sh:39`, `:456`) and validates a draft reply's refs, so this is a new subcommand (working name `ledger.sh lint-profile`), not a mode of `check`. Findings (warn, non-blocking):
  - jobs and Next/Parked items whose recorded repo belongs to the other profile;
  - threads and decisions with `--scope repo:<name>` of the other profile.
- Repair path is T20261207-248252 (`ledger.sh move`); the finding message should name it.
- Done when:
  - `ledger.sh lint-profile` prints one line per mismatching row with its ref;
  - rows with no recorded repo or an unresolvable profile are skipped silently;
  - `tests/ledger.bats` covers the subcommand: a mismatch, a match and an unresolvable repo.
