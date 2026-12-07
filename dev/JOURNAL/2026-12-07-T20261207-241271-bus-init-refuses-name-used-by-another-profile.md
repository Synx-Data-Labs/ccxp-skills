---
status: Done
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261207-340210, T20261207-874095]
owner: Shine
type: bug
description: bus init refuses a name another profile's bus config already uses, so two profiles cannot both register as work
claimed_by:
claimed_role:
scheduled: 2026-12-07
---

# T20261207-241271: `bus init` refuses a name another profile's config already uses (home/work mix-ups, part c)

## Problem

- **Type**: bug
- Part (c) of the home/work mix-up request; (a) is T20261207-340210, (b) is T20261207-874095.
- Real case, 2026-12-07: the home and work profile config dirs both said the name "work", so the home dispatcher registered on the bus as work and messages for work reached home.
- `_bus/bus.sh` `init` (cross-account bus, T20261122-234265) accepts a name without checking the other profiles' configs on the machine.
- Done when:
  - `bus init <name>` scans the other registered profiles' bus configs and exits non-zero with a message naming the clash (name and the profile dir that uses it) instead of registering;
  - re-running `init` with the profile's own existing name stays idempotent;
  - an explicit override flag is not added unless the design shows a need;
  - `tests/` (the bus bats file) covers a clash, an own-name rerun and a free name.

## Design

Design approved in-conversation 2026-12-07 (owner: "sure, go ahead"; /drive request).

- Root cause (verified): `bus_cmd_init` in `_bus/bus.sh` wrote the config without looking at any other profile's config.
- Chosen: `bus_name_clash` scans `~/.claude`, `~/.claude-*` (and the same under this profile's parent dir) plus `CCXP_BUS_PROFILE_DIRS` for a config whose `name` equals the requested one, skipping this profile's own dir; init exits 7 naming the dir. Rejected: an override flag (no need shown), and a registry-based check (agents.json holds only a path hash, cannot name the dir, and would block the legitimate two-path test shape).
- Limit: profile dirs outside those globs need `CCXP_BUS_PROFILE_DIRS`; the runtime `info` clash flag still catches the rest.

## Closed (2026-12-07)

- Shipped in the PR from branch `t20261207-241271-impl` (ccxp-skills).
- Clash refused, own-name rerun idempotent, free name passes, `~/.claude-*` found without override: `tests/bus.bats` (four new tests at the end of the file). Exit-code docs: `_bus/bus.sh` header, `_bus/README.md`, `bus/SKILL.md`.
- Quality probe: not run (record-only).

## Skills invoked

- TDD (`superpowers:test-driven-development`): no (tests written alongside)
- Verification (`superpowers:verification-before-completion`): yes, bats run before PR
- Systematic debugging: no
- Receiving code review: see PR
