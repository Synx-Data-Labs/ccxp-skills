---
status: Open
estimation: 1
type: spike
source: follow-up of T20261207-306853 (dev/docs/2026-12-08-ccxp-best-practice-research.md), 2026-12-08
related: T20261207-306853, E4
---

# T20261207-304946: Consent list: express standing allow and deny as native permission rules

## Problem

- **Type**: spike
- ccxp keeps an authorization list (`ccxp-authz.json`, `ledger.sh authz`). Claude Code permission rules apply in every mode and deny always wins; an auto-mode classifier is a second gate (preview).
- Question: which entries can be native allow or deny rules (E4, decisions to code), and what stays? Also check the claim reclaim sweep covers a dead session (lease expiry).
- Source report: `dev/docs/2026-12-08-ccxp-best-practice-research.md` (check the cited page again first; several features are research previews).
- Done looks like: a short written result (keep, adopt or drop) with a test or demo, and a follow-up implementation task if adopted.
