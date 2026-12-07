---
status: Open
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261207-874095, T20261207-241271]
owner: Shine
type: feature
description: Before dispatching, the dispatcher checks which Claude profile the target repo resolves to and warns or refuses when it is the other profile
---

# T20261207-340210: Dispatcher checks the target repo's profile before dispatch (home/work mix-ups, part a)

## Problem

- **Type**: feature
- Part (a) of the home/work mix-up request; (b) is T20261207-874095, (c) is T20261207-241271 (split to keep each at one script).
- Today `agent-pairing/assets/ccxp-agent.md` "Repo context per job" resolves repo, path and GitHub-account hint only; it never asks which Claude profile (home or work) owns the repo, so a job can start under the wrong profile's ledger, decisions and credentials.
- Check to add: resolve the repo's profile via direnv (`.envrc` setting `CLAUDE_CONFIG_DIR`) or `CCX_DRY_RUN=1 ccx` run in the repo, compare with the dispatcher's own `$CLAUDE_CONFIG_DIR`, and:
  - warn when they differ and the owner's message did not say so;
  - refuse (ask one question) when the repo clearly belongs to the other profile.
- Put the logic in a script under `agent-pairing/scripts/` (read-only; prints `same|other|unknown` plus the profile dir), and keep the persona text to one line, per the persona-size decision (d155).
- Done when:
  - the script returns the three outcomes for a fixture repo with and without `.envrc`;
  - the persona step calls it before every dispatch and records the profile in the ledger row;
  - `tests/agent_pairing.bats` covers same, other and unknown.
