---
status: Done
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261207-340210, T20261207-241271]
owner: Shine
type: feature
description: A lint (ledger.sh check) flags ledger rows, threads and decisions whose repo belongs to the other Claude profile
claimed_by:
claimed_role:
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

## Closed (2026-12-07)

- Shipped in the T20261207-874095 PR on ccxp-skills: `ledger.sh lint-profile` plus the shared resolver `_session/repo-profile.sh` (map file, then the repo's `.envrc` `CLAUDE_CONFIG_DIR`).
- Done criteria: one line per mismatch with its ref and the `move` repair; unresolvable or unscoped entries skipped silently; mismatch, match and unresolvable covered by the `lint-profile` tests in `tests/ledger.bats`.
- Scope limit (external/unverified): the ledger records a repo only on decisions (`--scope repo:<name>`); running, Next and Parked rows and threads have no repo field, so they cannot be flagged until one is recorded. The resolver of T20261207-340210 does not exist in this repo, so this resolver is the shared one for it to adopt. File a follow-up when rows start recording a repo.
- The claim for this task landed in the same PR as the implementation.

## Skills invoked

- TDD (`superpowers:test-driven-development`): no, tests written alongside the change
- Verification (`superpowers:verification-before-completion`): yes, full tests/ledger.bats before the PR
- Systematic debugging (`superpowers:systematic-debugging`): no
- Receiving code review (`superpowers:receiving-code-review`): see PR
