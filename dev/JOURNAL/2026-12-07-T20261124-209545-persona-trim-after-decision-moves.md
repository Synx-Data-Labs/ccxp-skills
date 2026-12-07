---
status: Done
estimation: 1
source: owner request 2026-11-24 (job 1524), epic E4
related: [T20261121-412600]
description: After the decision-to-code moves land, shrink the persona text to free room under the size cap; propose with persona-review.sh, apply with owner agreement
type: chore
claimed_by:
claimed_role:
---

# T20261124-209545: Persona trim after the decision moves (d155)

## Problem

- **Type**: chore
- Implements decision d155 (2026-11-24): keep the persona small by moving logic into skills and scripts; `/retro` improves the persona from the decisions log.
- Depends on (text, no blocked status): T20261124-395783 (CI-failure skill) and T20261124-290097 (merge-gate snippet) landing first; the d140 task-per-job rule is already mechanical (T20261121-412600) so its persona bullet and the ledger start-line text can shrink to a pointer.
- Run `retro/scripts/persona-review.sh size` for before and after bytes; replace each moved section with a 2 to 4 line pointer naming the skill and command; add or extend the bats key-rule test so every kept rule still appears in persona, skill or script.
- Persona edits only with the owner's agreement (the retro step proposes, never applies); the persona cap stays, headroom is the result.
- Retire when shipped: nothing; the owner or dispatcher may retire d140 after confirming the pointer.

## Done criteria

- Persona smaller than at task start by a stated byte count, `bats tests/agent_pairing.bats` green, key-rule test green.

## Design

- Owner request (2026-12-07): "distill the persona file ... move the logic out of the persona and move into skills or create new skills"; the dependency text above (T20261124-395783, T20261124-290097 first) is overridden by that request.
- Moves (persona bytes 48300 to 43446 before the new d85 bullet and tests; measured with `wc -c`):
  - Terms: detail to `agent-pairing/terms.md` "Agent rules"; persona keeps three lines.
  - CI failure response: procedure to the new `agent-pairing/ci-failure.md`; persona keeps a summary with the cap line.
  - Deleting things: trash and rm-guard detail to the new `agent-pairing/deleting.md`; persona keeps the prompt line.
  - Detached jobs: persona shortened to launch, results and the consent line; `bg-jobs.md` already held the rest.
- Tests: terms and CI-failure key-rule tests now check persona summary plus the doc; a new size test caps the persona at 44000 bytes.
- Not moved (next candidates by size): HUD job ledger 8000 B, Consent 5200 B, Ledger 3100 B, Writing a job prompt 3200 B.

## Closed (2026-12-07)

- Persona 48300 B to about 43400 B (-4900 B, -10%); cap stays 48500.
- Shipped with T20261207-302971 in one PR (job 1827). Follow-up: the next-candidate sections above, tracked by epic E2.
- Skills invoked: land, address-pr.
