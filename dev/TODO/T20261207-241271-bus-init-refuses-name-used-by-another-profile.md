---
status: In Progress
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261207-340210, T20261207-874095]
owner: Shine
type: bug
description: bus init refuses a name another profile's bus config already uses, so two profiles cannot both register as work
claimed_by: cc1-50ac6891:14cd0157ee09d8f8
claimed_role: interactive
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
