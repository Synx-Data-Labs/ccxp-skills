---
status: In Progress
estimation: 1
source: split from T20261202-792890 (phase of the thread-handling design), 2026-12-02
related: T20261202-792890
depends_on: [T20261202-367677]
description: Thread handling phase 3: HUD thread counts
claimed_by: cc1-50ac6891:d63e471e8084db92
claimed_role: interactive
scheduled: 2026-11-30
---

# T20261202-597494: Thread handling phase 3: HUD thread counts

## Problem

- **Type**: feature
- Phase 3 of T20261202-792890: the WORK cells (`hud/model.ts:1296-1315`) show thread counts by state (waiting-on-you, open, parked) next to `parked N`.
- Job numbers stay hidden in the HUD (owner decision 2026-11-24, `hud/model.ts:1286`); r stays internal.
- Read threads from the ledger JSON (schema 4) without breaking v3 files; tests in `hud/pure.test.ts`.
