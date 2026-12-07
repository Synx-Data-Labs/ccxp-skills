---
status: Open
estimation: 1
source: home-profile session patch request over the bus, owner "sure, go ahead", 2026-12-07 (job 1817)
related: [T20261207-874095, T20261207-101997]
owner: Shine
type: feature
description: ledger.sh move <ref> --to-ledger <path> moves a thread, Next item or decision to another profile's ledger, keeping refs and aliases resolvable
---

# T20261207-248252: `ledger.sh move <ref> --to-ledger <path>` for cross-profile moves

## Problem

- **Type**: feature
- `hud/scripts/ledger.sh` has no command to move a thread, Next item or decision into another profile's ledger; job 771 did it by hand with `CCXP_LEDGER_FILE`.
- Add `ledger.sh move <ref> --to-ledger <path>`:
  - supports thread, Next item (`n<k>`) and decision (`d<n>`) refs; decisions follow the target ledger's decisions file (`CCXP_DECISIONS_FILE` rules);
  - copies the entry into the target (new ref there, own counter), then closes the source entry with a pointer to the new ref, so the old ref and its aliases still resolve and say where the item went;
  - serialized by the same locks as the writers; never partial (target written first, source closed second; a failure leaves the source open).
- Pairs with T20261207-874095 (the lint names this command as the repair) and T20261207-101997 (stored context paths must stay valid in the target ledger).
- Done when:
  - a move of each of the three kinds is covered in `tests/ledger.bats`, including old-ref lookup after the move and a failed target write;
  - `hud/scripts/ledger.md` and the usage header document `move`.
