---
status: Done
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261207-874095, T20261207-241271]
owner: Shine
type: feature
description: Before dispatching, the dispatcher checks which Claude profile the target repo resolves to and warns or refuses when it is the other profile
claimed_by:
claimed_role:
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

## Design

- Decision (this task's own, d85): `repo-profile.sh <path>` reads the nearest `.envrc` at or above the repo for `CLAUDE_CONFIG_DIR` (this covers `source_up` repos, where the value sits in a parent `.envrc`), then falls back to `direnv exec`; `CCX_DRY_RUN=1 ccx` is not used because it needs the owner's wrapper installed.
- Output `same|other|unknown <dir>`, always exit 0 (2 = usage); persona step: `other` asks one question unless the owner's message said so; the result goes in the job's context file (the ledger row has no profile field and `ledger.sh` stays untouched).
- Alternatives rejected: refusing on `other` outright (the owner may mean it); a ledger column (changes ledger internals owned by another job).

## Done criteria

- Three outcomes with and without `.envrc`: `tests/repo_profile.bats` (same, other, parent `.envrc`, unknown, nearest wins, default profile, usage).
- Persona calls it before every dispatch: `tests/agent_pairing.bats` "Repo context per job runs the profile check".

## Closed (2026-12-07)

- Shipped in the PR that also carries T20261207-273253 (job 1827); the claim and design PRs were skipped on the owner chat request.
- Skills invoked: land, address-pr.
