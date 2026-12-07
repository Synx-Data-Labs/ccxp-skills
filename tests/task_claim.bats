#!/usr/bin/env bats
# Tests for _session/task_claim.sh — the durable, main-resident task-claim lib.
#
# Pure logic (frontmatter get/set, the own-or-defer decision, the reclaim
# decision, claimant-id format, PR-ownership derivation) is tested by sourcing
# the script. The keystone test exercises the CORRECTNESS INVARIANT against real
# git: two concurrent claims of the same task MUST collide at merge — that
# conflict IS the lock. The thin gh/git I/O wrappers (_tc_pr_activity_days,
# _tc_days_since_last_commit, _tc_resolve_task_location, _tc_fetch_fm_field) are
# integration surface; _tc_pr_owner's DECISION is exercised by stubbing them.

bats_require_minimum_version 1.5.0
load test_helper
setup() {
  # Per-test claimant state: the machine-id and secret are cached under
  # ~/.claude/state by default, and tests must neither read the developer's
  # real identity nor write to their home directory.
  isolate_claimant_state
  # Dispatch block is guarded by [ "${BASH_SOURCE[0]}" = "${0}" ], so sourcing
  # is side-effect-free.
  source "$REPO_ROOT/_session/task_claim.sh"
  # Older tests assert on exact `run` output (stdout+stderr merged); the
  # local-only warning has its own tests below, which unset this.
  export TASK_CLAIM_QUIET=1
}

_mk_task_file() {
  # $1 path → a task file whose BODY also contains decoy "status:"/"claimed_by:"/
  # "owner:" lines, so we prove fm_get/fm_set touch ONLY the leading frontmatter
  # fence. `owner:` is the informal human-assignee field and must never be touched.
  cat > "$1" <<'EOF'
---
name: Demo task
estimation: 1h
status: Open
owner: Alex
claimed_by:
priority: Low
---

# T-demo

## Notes
status: this BODY line must never be touched
claimed_by: nor this BODY line
owner: nor this human-assignee BODY line
EOF
}

# --- frontmatter get/set (pure) ---------------------------------------------

@test "_tc_fm_get reads a frontmatter field and returns empty for an empty one" {
  f="$BATS_TEST_TMPDIR/t.md"; _mk_task_file "$f"
  [ "$(_tc_fm_get "$f" status)" = "Open" ]
  [ -z "$(_tc_fm_get "$f" claimed_by)" ]
}

@test "_tc_fm_get ignores body lines that look like frontmatter fields" {
  f="$BATS_TEST_TMPDIR/t.md"; _mk_task_file "$f"
  [ "$(_tc_fm_get "$f" status)" = "Open" ]
}

@test "_tc_fm_set replaces an existing field and leaves the body untouched" {
  f="$BATS_TEST_TMPDIR/t.md"; _mk_task_file "$f"
  _tc_fm_set "$f" status "In Progress"
  [ "$(_tc_fm_get "$f" status)" = "In Progress" ]
  grep -qx 'status: this BODY line must never be touched' "$f"
  grep -qx 'claimed_by: nor this BODY line' "$f"
}

@test "_tc_fm_set never touches the human-assignee owner: field" {
  f="$BATS_TEST_TMPDIR/t.md"; _mk_task_file "$f"
  _tc_fm_set "$f" claimed_by "sid@host"
  # the human owner is preserved exactly
  [ "$(_tc_fm_get "$f" owner)" = "Alex" ]
}

@test "_tc_fm_set with an empty value writes a bare 'field:' (no trailing space)" {
  f="$BATS_TEST_TMPDIR/t.md"; _mk_task_file "$f"
  _tc_fm_set "$f" claimed_by "x@h"
  _tc_fm_set "$f" claimed_by ""
  grep -qx 'claimed_by:' "$f"
}

@test "_tc_fm_set inserts an absent field before the closing fence" {
  f="$BATS_TEST_TMPDIR/t.md"
  printf -- '---\nstatus: Open\n---\n\nbody\n' > "$f"
  _tc_fm_set "$f" claimed_by "x@h"
  [ "$(_tc_fm_get "$f" claimed_by)" = "x@h" ]
  [ "$(grep -c -- '^---$' "$f")" -eq 2 ]
}

@test "_tc_fm_set consumes continuation lines of a multi-line value it overwrites" {
  # T20260925-383305: a plain YAML scalar folds across lines when continuation
  # lines are indented more than the key. _tc_fm_set must consume ALL of the
  # old value's continuation lines when it replaces the field, not just its
  # first line — mirrors the live repro from T20260916-232402.
  f="$BATS_TEST_TMPDIR/t.md"
  printf -- '%s\n' \
    '---' \
    'status: Review — SUPERVISED (needs a human' \
    '  with real access; some detail' \
    '  continues here)' \
    'claimed_by: x@h' \
    '---' \
    '' \
    'body' \
    > "$f"
  _tc_fm_set "$f" status "In Progress"
  [ "$(_tc_fm_get "$f" status)" = "In Progress" ]
  # no leftover continuation-line text survives anywhere in the file.
  # NOTE: "! grep ..." as a bare statement is exempt from bats'/bash's
  # errexit (POSIX: a command whose status is inverted via ! never
  # triggers `set -e`), so a bare negated grep here would silently pass
  # even when the match IS found — use `run` to capture the real status.
  run grep -q "continues here" "$f"
  [ "$status" -ne 0 ]
  run grep -q "with real access" "$f"
  [ "$status" -ne 0 ]
  # frontmatter wasn't corrupted/widened — still exactly 2 fence lines
  [ "$(grep -c -- '^---$' "$f")" -eq 2 ]
  # the field immediately after the multi-line value is untouched
  [ "$(_tc_fm_get "$f" claimed_by)" = "x@h" ]
}

@test "_tc_fm_set: frontmatter re-parses cleanly as YAML after overwriting a multi-line value" {
  command -v python3 >/dev/null 2>&1 || skip "python3 unavailable"
  python3 -c 'import yaml' 2>/dev/null || skip "pyyaml unavailable"
  f="$BATS_TEST_TMPDIR/t.md"
  printf -- '%s\n' \
    '---' \
    'status: Review — SUPERVISED (needs a human' \
    '  with real access; some detail' \
    '  continues here)' \
    'claimed_by: x@h' \
    '---' \
    '' \
    'body' \
    > "$f"
  _tc_fm_set "$f" status "In Progress"
  run python3 -c "
import sys, yaml
with open(sys.argv[1]) as fh:
    text = fh.read()
fm = text.split('---', 2)[1]
doc = yaml.safe_load(fm)
assert doc['status'] == 'In Progress', doc['status']
assert doc['claimed_by'] == 'x@h', doc['claimed_by']
print('ok')
" "$f"
  [ "$status" -eq 0 ]
  [ "$output" = "ok" ]
}

@test "_tc_fm_set consumes a BLANK line inside the folded continuation (not just indented ones)" {
  # A whitespace-only skip test (/^[ \t]/) stops skipping on the first
  # completely blank line inside a multi-line value's fold, leaking every
  # continuation line AFTER it. A continuation line can legitimately be
  # blank (a plain scalar's fold can contain one), so the skip condition
  # must treat "indented OR blank" as still-continuing, not just indented.
  f="$BATS_TEST_TMPDIR/t.md"
  printf -- '%s\n' \
    '---' \
    'status: Review — SUPERVISED (needs a human' \
    '  with real access' \
    '' \
    '  continues here after a blank line)' \
    'claimed_by: x@h' \
    '---' \
    '' \
    'body' \
    > "$f"
  _tc_fm_set "$f" status "In Progress"
  [ "$(_tc_fm_get "$f" status)" = "In Progress" ]
  run grep -q "continues here after a blank line" "$f"
  [ "$status" -ne 0 ]
  run grep -q "with real access" "$f"
  [ "$status" -ne 0 ]
  [ "$(grep -c -- '^---$' "$f")" -eq 2 ]
  [ "$(_tc_fm_get "$f" claimed_by)" = "x@h" ]
}

# --- own-or-defer decision (the anti-steal core) ----------------------------

@test "_tc_decide: empty or 'none' -> none (free to take)" {
  [ "$(_tc_decide '' me)" = "none" ]
  [ "$(_tc_decide none me)" = "none" ]
}

@test "_tc_decide: same claimant -> mine (idempotent, not a steal)" {
  [ "$(_tc_decide me me)" = "mine" ]
}

@test "_tc_decide: different claimant -> other (MUST NOT steal)" {
  [ "$(_tc_decide someoneelse me)" = "other" ]
}

# --- reclaim decision (pure) ------------------------------------------------
# Signature: _tc_reclaim_decide <status> <claimed_by> <commit_days> <pr_days> <stale>
# (T20260622-404636: the old has_pr=1->live exclusion was replaced by PR-activity
#  gating; the irrelevant signal is large — 99999 — so the AND reduces to "the
#  relevant signal is stale".)

@test "_tc_reclaim_decide: non-active status -> live" {
  [ "$(_tc_reclaim_decide Open c 99 99 2)" = "live" ]
  [ "$(_tc_reclaim_decide Done c 99 99 2)" = "live" ]
}

@test "_tc_reclaim_decide: active but unclaimed -> live" {
  [ "$(_tc_reclaim_decide "In Progress" '' 99 99 2)" = "live" ]
}

@test "_tc_reclaim_decide: no-PR task, recent commit on main -> live" {
  # pr_days large (no open PR); commit on main is recent -> live.
  # claimed_by is session-shaped ("h:/p") so the T20260724-312324 format
  # pre-check doesn't short-circuit these staleness-window cases.
  [ "$(_tc_reclaim_decide "In Progress" h:/p 0 99999 2)" = "live" ]
}

@test "_tc_reclaim_decide: no-PR task, stale commit -> reclaimable" {
  [ "$(_tc_reclaim_decide "In Progress" h:/p 3 99999 2)" = "reclaimable" ]
  [ "$(_tc_reclaim_decide Review h:/p 2 99999 2)" = "reclaimable" ]
}

@test "_tc_reclaim_decide: a NARRATED status (documented /todo convention) is matched like its bare token (T20260925-244717)" {
  # Identical commit_days/pr_days/stale as the bare-token cases above — only
  # the status string gains a narration suffix. Before the fix, the exact
  # `case` match missed every one of these and returned "live" regardless of
  # how stale commit_days/pr_days were.
  [ "$(_tc_reclaim_decide "Review — implementation complete, PR #3416 open" h:/p 3 99999 2)" = "reclaimable" ]
  [ "$(_tc_reclaim_decide "In Progress — SUPERVISED (needs VPN)" h:/p 3 99999 2)" = "reclaimable" ]
  [ "$(_tc_reclaim_decide "In Progress — design PR skipped (self-evident fix)" h:/p 3 99999 2)" = "reclaimable" ]
  # A fresh signal still protects a narrated status, same as a bare one.
  [ "$(_tc_reclaim_decide "Review — implementation complete, PR #3416 open" h:/p 0 99999 2)" = "live" ]
}

@test "_tc_reclaim_decide: open-PR task, RECENT PR activity -> live (no longer auto-blocked, but live work protected)" {
  # commit_days large (work sits on the unmerged PR branch, invisible on main);
  # the PR was touched recently (push/comment/review) -> live, NOT reclaimed.
  [ "$(_tc_reclaim_decide "In Progress" h:/p 99999 0 2)" = "live" ]
  [ "$(_tc_reclaim_decide Review h:/p 99999 1 2)" = "live" ]
}

@test "_tc_reclaim_decide: open-PR task, ABANDONED PR -> reclaimable (the T20260622-404636 fix)" {
  # The case the old has_pr=1->live rule leaked forever: an open PR under a dead
  # owner, untouched past the window, is now reclaimable.
  [ "$(_tc_reclaim_decide "In Progress" h:/p 99999 3 2)" = "reclaimable" ]
  [ "$(_tc_reclaim_decide Review h:/p 99999 5 2)" = "reclaimable" ]
}

@test "_tc_reclaim_decide: BOTH signals must be stale (AND) -> live if either is fresh" {
  [ "$(_tc_reclaim_decide "In Progress" h:/p 0 9 2)" = "live" ]   # fresh commit, stale PR
  [ "$(_tc_reclaim_decide "In Progress" h:/p 9 0 2)" = "live" ]   # stale commit, fresh PR
}

# --- T20260724-312324: non-session claimant format pre-check ---------------
# A claimed_by value that isn't the "<host>:<path>" shape _tc_claimant_id
# produces (T20260721-132681's fix) is deliberately human-assigned (e.g. a
# maintainer hand-editing claimed_by to a bare name to take a task off the
# autonomous loop) and must NEVER be auto-reclaimed, regardless of how stale
# the git/PR activity signals are.

@test "_tc_reclaim_decide: non-session claimant (bare name, no colon) -> live even with fully stale signals" {
  [ "$(_tc_reclaim_decide "In Progress" Alex 99 99 2)" = "live" ]
  [ "$(_tc_reclaim_decide Review Alex 99999 99999 2)" = "live" ]
}

@test "_tc_reclaim_decide: non-session claimant (colon but no absolute-path shape) -> live" {
  # Guards against a loose "has a colon" check matching non-claimant-shaped
  # values that happen to contain ':' (e.g. a time-of-day or ratio string).
  [ "$(_tc_reclaim_decide "In Progress" notahost:notapath 99 99 2)" = "live" ]
}

@test "_tc_reclaim_decide: human email/mention override ('@' but not legacy sid shape) -> live" {
  # Guards against a loose "has an '@'" check matching a human-assigned
  # override that happens to contain '@' (an email address, or an
  # '@'-mention) — must still be treated as human-assigned and NEVER
  # auto-reclaimed, not misread as the legacy "<sid>@<machine>" shape.
  [ "$(_tc_reclaim_decide "In Progress" alex@example.com 99 99 2)" = "live" ]
  [ "$(_tc_reclaim_decide "In Progress" @Alex 99 99 2)" = "live" ]
}

@test "_tc_reclaim_decide: session-shaped claimant ('h:/p') is NOT caught by the format pre-check" {
  # Sanity check that the format pre-check doesn't over-fire on the normal
  # shape — reclaimability still falls through to the staleness window.
  [ "$(_tc_reclaim_decide "In Progress" h:/p 99 99 2)" = "reclaimable" ]
}

@test "_tc_reclaim_decide: LEGACY '<sid>@<machine>' claimant is also session-shaped, not human-assigned" {
  # Pre-T20260615-169917 claims (e.g. real board data like 8d907ecf@cdw) must
  # still age out via this staleness window ("ages out via the reclaim sweep",
  # per the "legacy <sid>@<machine> claim" test above) — the format pre-check
  # must not conflate "not the CURRENT shape" with "human-assigned".
  [ "$(_tc_reclaim_decide "In Progress" deadbeef@cdw 99 99 2)" = "reclaimable" ]
}

# --- T20260911-698434: cc1- claimant shape (reader, landed before the writer) -

@test "_tc_reclaim_decide: cc1- claimant is session-shaped -> subject to the staleness window" {
  # The whole point of landing this arm first: without it a cc1- value
  # matches neither the "<host>:<path>" nor the legacy "<sid>@<machine>"
  # shape, falls to the human-override branch, and becomes permanently
  # unreclaimable.
  [ "$(_tc_reclaim_decide "In Progress" cc1-a1b2c3d4:9f8e7d6c5b4a3210 99 99 2)" = "reclaimable" ]
  [ "$(_tc_reclaim_decide Review cc1-a1b2c3d4:9f8e7d6c5b4a3210 99 99 2)" = "reclaimable" ]
}

@test "_tc_reclaim_decide: cc1- claimant still respects a fresh signal -> live" {
  [ "$(_tc_reclaim_decide "In Progress" cc1-a1b2c3d4:9f8e7d6c5b4a3210 0 99999 2)" = "live" ]
}

@test "_tc_reclaim_decide: a LEGACY plaintext claim whose host begins 'cc1-' is not confused for the new shape" {
  # `cc1-box:/home/x` is a <host>:<path> claim from a machine named
  # "cc1-box"; it must match the *:/* arm, not the anchored cc1- regex.
  # Both are session-shaped, so the observable outcome is the same — the
  # test pins that neither arm ordering nor the anchor lets it fall through
  # to the human-override branch.
  [ "$(_tc_reclaim_decide "In Progress" cc1-box:/home/x 99 99 2)" = "reclaimable" ]
}

@test "_tc_reclaim_decide: cc1--prefixed values that are NOT the exact shape stay human-assigned" {
  # The anchor is what makes this hold: a bare "cc1-" glob would have
  # swallowed all of these and silently made hand-assigned tasks reclaimable.
  [ "$(_tc_reclaim_decide "In Progress" cc1-Alex 99 99 2)" = "live" ]
  [ "$(_tc_reclaim_decide "In Progress" cc1-a1b2c3d4 99 99 2)" = "live" ]                      # no path-hash
  [ "$(_tc_reclaim_decide "In Progress" cc1-a1b2c3d4:9f8e 99 99 2)" = "live" ]                 # hash too short
  [ "$(_tc_reclaim_decide "In Progress" cc1-A1B2C3D4:9f8e7d6c5b4a3210 99 99 2)" = "live" ]     # uppercase, not our emitter
  [ "$(_tc_reclaim_decide "In Progress" cc2-a1b2c3d4:9f8e7d6c5b4a3210 99 99 2)" = "live" ]     # unknown version
}

# --- T20260724-312324: live-run/PID liveness pre-check ----------------------
# An optional 6th arg carries the caller-gathered liveness signal (in-progress
# GH Actions run, or a live local PID for a same-host claim) — "1" means live,
# anything else (including omitted, for back-compat with every test above)
# means "no live signal observed".

@test "_tc_reclaim_decide: live_signal=1 -> live even with fully stale git/PR activity" {
  [ "$(_tc_reclaim_decide "In Progress" h:/p 99999 99999 2 1)" = "live" ]
}

@test "_tc_reclaim_decide: live_signal omitted (back-compat) -> unchanged staleness-window behavior" {
  [ "$(_tc_reclaim_decide "In Progress" h:/p 99999 99999 2)" = "reclaimable" ]
}

@test "_tc_reclaim_decide: live_signal explicitly empty/0 -> unchanged staleness-window behavior" {
  [ "$(_tc_reclaim_decide "In Progress" h:/p 99999 99999 2 '')" = "reclaimable" ]
  [ "$(_tc_reclaim_decide "In Progress" h:/p 99999 99999 2 0)" = "reclaimable" ]
}

# --- claimant-id format (working-dir identity; T20260615-169917) ------------

@test "_tc_claimant_id is the cc1- shape and carries no hostname, user or path" {
  claimant_clone_path() { printf '/home/u/clone'; }
  local id; id="$(_tc_claimant_id)"
  claimant_is_current_shape "$id"
  # The privacy contract: none of the inputs may survive into the value that
  # gets committed to `main` (T20260911-698434).
  [[ "$id" != *"$(hostname)"* ]]
  [[ "$id" != *"/home/u/clone"* ]]
  [[ "$id" != *"/Users/"* && "$id" != *"/home/"* ]]
}

@test "_tc_claimant_id is stable per clone and distinct across clones" {
  claimant_clone_path() { printf '/clone/a'; }
  local a b c; a="$(_tc_claimant_id)"; b="$(_tc_claimant_id)"
  claimant_clone_path() { printf '/clone/b'; }
  c="$(_tc_claimant_id)"
  [ "$a" = "$b" ]
  [ "$a" != "$c" ]
}

@test "_tc_claimant_id ignores hostname drift on the same machine (the T20260911-698434 repro)" {
  # The original failure: a claim stamped under one hostname read as foreign
  # after Tailscale changed what `hostname` returns, on the same box and clone.
  claimant_clone_path() { printf '/clone/x'; }
  hostname() { printf 'oldname.local'; }
  local before; before="$(_tc_claimant_id)"
  hostname() { printf 'newname-1.tailnet.ts.net'; }
  local after; after="$(_tc_claimant_id)"
  [ "$before" = "$after" ]
}

@test "_tc_claimant_id fails closed when the state dir cannot be written" {
  # Never degrade to a hostname (reintroduces the leak) and never mint an
  # ephemeral secret (the agent would stop recognising its own prior claim —
  # the exact false-owned: bug this task exists to kill).
  CLAIMANT_STATE_DIR="/proc/cannot-create-here"
  run _tc_claimant_id
  [ "$status" -ne 0 ]
  [ -z "$output" ] || [[ "$output" != cc1-* ]]
}

@test "same clone + churning session-id resolves to the same claimant (no double-claim)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"
  # real _tc_claimant_id; mock the underlying helpers. session_cc_session_id is
  # mocked to a CHANGING value to simulate the per-invocation churn that defeated
  # the old <sid>@<host> identity — this is a true regression guard: under the
  # old code _tc_claimant_id read session_cc_session_id and the 2nd acquire would
  # be 'claimed:' (exit 3); the new id must ignore it and resolve to 'mine'.
  claimant_clone_path() { printf '/clone/x'; }
  session_cc_session_id() { printf 'sess-one'; }
  run _tc_acquire T1; [ "$status" -eq 0 ]; [ "$output" = "acquired" ]
  session_cc_session_id() { printf 'sess-two'; }   # fresh CC invocation, same clone
  run _tc_acquire T1; [ "$status" -eq 0 ]; [ "$output" = "mine" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-demo.md" claimed_by)" = "$(_tc_claimant_id)" ]
  claimant_is_current_shape "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-demo.md" claimed_by)"
}

# --- release-on-pickup (the accumulation fix) -------------------------------

@test "release-others frees every task held by self, leaving other sessions' claims" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _mk_task_file "$TASK_CLAIM_DIR/T2-b.md"
  _mk_task_file "$TASK_CLAIM_DIR/T3-c.md"

  # self accumulates two claims (acquire does NOT auto-release — that's the bug
  # release-others cleans up at the pick step).
  _tc_claimant_id() { printf 'box:/clone'; }
  _tc_acquire T1 >/dev/null
  _tc_acquire T2 >/dev/null
  # a different session holds T3.
  _tc_claimant_id() { printf 'other:/elsewhere'; }
  _tc_acquire T3 >/dev/null

  _tc_claimant_id() { printf 'box:/clone'; }
  run _tc_release_others
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^released:T1-a$'
  echo "$output" | grep -q '^released:T2-b$'
  ! echo "$output" | grep -q 'T3'
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_by)" ]
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T2-b.md" claimed_by)" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T3-c.md" claimed_by)" = "other:/elsewhere" ]
  # freed tasks return to the pickable pool
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" status)" = "Open" ]
}

@test "release-others clears claimed_role alongside claimed_by (T20260922-229218)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  _tc_acquire T1 >/dev/null
  # sanity: acquire actually sets claimed_role, so this test exercises a real clear
  [ -n "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_role)" ]
  run _tc_release_others
  [ "$status" -eq 0 ]
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_by)" ]
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_role)" ]
}

@test "release-others [except-id] keeps the about-to-be-acquired task" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _mk_task_file "$TASK_CLAIM_DIR/T2-b.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  _tc_acquire T1 >/dev/null
  _tc_acquire T2 >/dev/null
  run _tc_release_others T2
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^released:T1-a$'
  ! echo "$output" | grep -q 'T2'
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_by)" ]            # T1 freed
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T2-b.md" claimed_by)" = "box:/clone" ]  # T2 kept
}

@test "release-others + acquire enforces <=1 active claim (N -> N+1 pickup)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _mk_task_file "$TASK_CLAIM_DIR/T2-b.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  _tc_release_others T1 >/dev/null      # nothing held yet → no-op
  run _tc_acquire T1; [ "$output" = "acquired" ]
  # the pick-step sequence for moving to T2: release-others (except T2) then acquire
  _tc_release_others T2 >/dev/null      # frees the prior claim T1
  run _tc_acquire T2; [ "$output" = "acquired" ]
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_by)" ]   # prior claim released
  [ -n "$(_tc_fm_get "$TASK_CLAIM_DIR/T2-b.md" claimed_by)" ]   # only T2 held now
}

@test "legacy <sid>@<machine> claim still parses, defers, and clears (age-out)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"
  # a claim written by pre-upgrade code
  _tc_fm_set "$TASK_CLAIM_DIR/T1-demo.md" claimed_by "abc12345@oldbox"
  _tc_fm_set "$TASK_CLAIM_DIR/T1-demo.md" status "In Progress"
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-demo.md" claimed_by)" = "abc12345@oldbox" ]   # parses
  # a new-format session sees it as someone else's → defers, never steals
  _tc_claimant_id() { printf 'box:/clone'; }
  run _tc_acquire T1
  [ "$status" -eq 3 ]; [ "$output" = "claimed:abc12345@oldbox" ]
  # release-others ignores it (not mine) — it ages out via the reclaim sweep / release
  run _tc_release_others
  [ "$status" -eq 0 ]; [ -z "$output" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-demo.md" claimed_by)" = "abc12345@oldbox" ]
  run _tc_release T1
  [ "$status" -eq 0 ]
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-demo.md" claimed_by)" ]
}

@test "release-others preserves Blocked/Review/terminal status, frees only In Progress" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-in-progress.md"
  _mk_task_file "$TASK_CLAIM_DIR/T2-blocked.md"
  _mk_task_file "$TASK_CLAIM_DIR/T3-review.md"
  _mk_task_file "$TASK_CLAIM_DIR/T4-done.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  for t in T1 T2 T3 T4; do _tc_acquire "$t" >/dev/null; done
  # the compound blocked status is what production writes — must NOT become Open
  _tc_fm_set "$TASK_CLAIM_DIR/T2-blocked.md" status "Blocked by T20251111-999999"
  _tc_fm_set "$TASK_CLAIM_DIR/T3-review.md"  status "Review"
  _tc_fm_set "$TASK_CLAIM_DIR/T4-done.md"    status "Done"
  run _tc_release_others
  [ "$status" -eq 0 ]
  # every task loses the claim ...
  for f in T1-in-progress T2-blocked T3-review T4-done; do
    [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/$f.md" claimed_by)" ]
  done
  # ... but only In Progress returns to the pool; the rest keep their status
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-in-progress.md" status)"  = "Open" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T2-blocked.md" status)" = "Blocked by T20251111-999999" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T3-review.md" status)"  = "Review" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T4-done.md" status)"    = "Done" ]
}

@test "release-others keeps status Design (completed design pass), still resets In Progress to Open (T20260730-256265)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-in-progress.md"
  _mk_task_file "$TASK_CLAIM_DIR/T2-design.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  for t in T1 T2; do _tc_acquire "$t" >/dev/null; done
  _tc_fm_set "$TASK_CLAIM_DIR/T2-design.md" status "Design"
  run _tc_release_others
  [ "$status" -eq 0 ]
  for f in T1-in-progress T2-design; do
    [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/$f.md" claimed_by)" ]
  done
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-in-progress.md" status)" = "Open" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T2-design.md" status)" = "Design" ]
}

@test "release-others scans PARKING: frees a self-held parked task (status preserved)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  PARKING="$BATS_TEST_TMPDIR/dev/PARKING"; mkdir -p "$PARKING"   # sibling of TODO
  _mk_task_file "$PARKING/T9-parked.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  _tc_fm_set "$PARKING/T9-parked.md" claimed_by "box:/clone"
  _tc_fm_set "$PARKING/T9-parked.md" status "Parked"
  run _tc_release_others
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^released:T9-parked$'
  [ -z "$(_tc_fm_get "$PARKING/T9-parked.md" claimed_by)" ]
  [ "$(_tc_fm_get "$PARKING/T9-parked.md" status)" = "Parked" ]   # terminal — preserved
}

@test "release-others [except-id] protects a PARKED task being resumed (TODO-only finder would clobber it)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  PARKING="$BATS_TEST_TMPDIR/dev/PARKING"; mkdir -p "$PARKING"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _mk_task_file "$PARKING/T2-parked.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  _tc_acquire T1 >/dev/null
  _tc_fm_set "$PARKING/T2-parked.md" claimed_by "box:/clone"
  _tc_fm_set "$PARKING/T2-parked.md" status "Parked"
  # resuming the parked T2: release all mine EXCEPT T2 (which lives in PARKING)
  run _tc_release_others T2
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^released:T1-a$'
  ! echo "$output" | grep -q 'T2'
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_by)" ]              # T1 freed
  [ "$(_tc_fm_get "$PARKING/T2-parked.md" claimed_by)" = "box:/clone" ]   # parked except KEPT
}

@test "release-mine dispatcher verb is still accepted as a backward-compatible alias for release-others" {
  # T20260720-113930: release-mine was renamed to release-others (the argument
  # is an except-id, not the task to release — the old name read as a sibling
  # of `release <id>`, which caused a real mix-up). The old verb string must
  # keep working for any caller/doc that hasn't migrated yet — routes through
  # _tc_main, not the renamed function directly, so this actually exercises the
  # dispatcher's case statement rather than just the implementation.
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _mk_task_file "$TASK_CLAIM_DIR/T2-b.md"
  _tc_claimant_id() { printf 'box:/clone'; }
  _tc_acquire T1 >/dev/null
  _tc_acquire T2 >/dev/null
  run _tc_main release-mine T2
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^released:T1-a$'
  ! echo "$output" | grep -q 'T2'
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_by)" ]            # T1 freed
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T2-b.md" claimed_by)" = "box:/clone" ]  # T2 kept

  # and the new name, through the same dispatcher, behaves identically
  _tc_acquire T1 >/dev/null
  run _tc_main release-others T2
  [ "$status" -eq 0 ]
  echo "$output" | grep -q '^released:T1-a$'
  [ -z "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-a.md" claimed_by)" ]
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T2-b.md" claimed_by)" = "box:/clone" ]
}

# --- verb round-trip --------------------------------------------------------

@test "acquire -> read -> (idempotent) -> defer-other -> release round-trip" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"
  mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"

  _tc_claimant_id() { printf 'sidA@h'; }
  run _tc_acquire T1
  [ "$status" -eq 0 ]; [ "$output" = "acquired" ]
  run _tc_read T1
  # acquire writes "In Progress" (T20260809-355059)
  [ "$output" = "$(printf 'In Progress\tsidA@h')" ]
  # human owner: is preserved across acquire
  [ "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-demo.md" owner)" = "Alex" ]

  # idempotent re-acquire by the same claimant
  run _tc_acquire T1
  [ "$status" -eq 0 ]; [ "$output" = "mine" ]

  # a different session must be refused (exit 3, reports the holder)
  _tc_claimant_id() { printf 'sidB@h'; }
  run _tc_acquire T1
  [ "$status" -eq 3 ]; [ "$output" = "claimed:sidA@h" ]

  # release by the claimant clears claimed_by
  _tc_claimant_id() { printf 'sidA@h'; }
  run _tc_release T1
  [ "$status" -eq 0 ]; [ "$output" = "released" ]
  run _tc_read T1
  [ "$output" = "$(printf 'Open\t')" ]
}

@test "acquire on an unknown task id fails cleanly (exit 2)" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  run _tc_acquire T-nope
  [ "$status" -eq 2 ]
}

# --- KEYSTONE: the conflict-guarantee (the lock itself) ---------------------

@test "two concurrent claims of the same task COLLIDE at git merge (the lock)" {
  repo="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$repo/dev/TODO"
  cd "$repo"
  git init -q
  git_identity "$repo" t@t t
  _mk_task_file "$repo/dev/TODO/T1-demo.md"
  git add -A && git commit -qm base   # T0: claimed_by empty on main
  base="$(git rev-parse HEAD)"

  TASK_CLAIM_DIR="$repo/dev/TODO"

  # Session A branches off T0 and claims.
  git checkout -q -b sessA "$base"
  _tc_claimant_id() { printf 'sidA@host'; }
  run _tc_acquire T1; [ "$status" -eq 0 ]; [ "$output" = "acquired" ]
  git commit -qam "claim by A"

  # Session B branches off the SAME T0 and claims (it never saw A's claim).
  git checkout -q -b sessB "$base"
  _tc_claimant_id() { printf 'sidB@host'; }
  run _tc_acquire T1; [ "$status" -eq 0 ]; [ "$output" = "acquired" ]
  git commit -qam "claim by B"

  # A merges to main first — wins the lock.
  git checkout -q -b mainline "$base"
  run git merge --no-edit sessA
  [ "$status" -eq 0 ]

  # B now tries to land on top of A. The claimed_by line diverges from the
  # common base, so the merge MUST conflict — B cannot silently double-claim.
  run git merge --no-edit sessB
  [ "$status" -ne 0 ]
  grep -q '^<<<<<<<' "$repo/dev/TODO/T1-demo.md"
  grep -q 'sidA@host' "$repo/dev/TODO/T1-demo.md"
}

@test "rebasing the loser onto the winner also conflicts (merge-queue path)" {
  repo="$BATS_TEST_TMPDIR/repo2"
  mkdir -p "$repo/dev/TODO"
  cd "$repo"
  git init -q
  git_identity "$repo" t@t t
  _mk_task_file "$repo/dev/TODO/T1-demo.md"
  git add -A && git commit -qm base
  base="$(git rev-parse HEAD)"
  TASK_CLAIM_DIR="$repo/dev/TODO"

  git checkout -q -b winner "$base"
  _tc_claimant_id() { printf 'sidA@host'; }
  _tc_acquire T1 >/dev/null; git commit -qam "A"

  git checkout -q -b loser "$base"
  _tc_claimant_id() { printf 'sidB@host'; }
  _tc_acquire T1 >/dev/null; git commit -qam "B"

  # Simulate a merge queue rebasing the loser's claim onto the winner's main.
  run git rebase winner
  [ "$status" -ne 0 ]   # rebase stops on conflict — loser is ejected, re-picks
  git rebase --abort 2>/dev/null || true
}

# --- iso/epoch (pure) -------------------------------------------------------

@test "_tc_iso_to_epoch round-trips a known timestamp; empty on garbage" {
  [ "$(_tc_iso_to_epoch 2021-01-01T00:00:00Z)" = "1609459200" ]
  [ -z "$(_tc_iso_to_epoch garbage)" ]
}

# --- PR ownership derived from the task claim (T20260622-404636) ------------
# _tc_pr_owner's DECISION is pure once the three I/O seams are stubbed:
#   session_pr_task_id (PR->task id), _tc_resolve_task_location (task id->repo/path),
#   _tc_fetch_fm_field (repo/path->claimed_by on main). We pin _tc_claimant_id too.

@test "pr-owner: PR maps to no task -> untracked" {
  session_pr_task_id() { printf ''; }
  [ "$(_tc_pr_owner 123)" = "untracked" ]
}

@test "pr-owner: task is unclaimed -> free" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { printf 'O/R\tdev/TODO/T20260622-404636-x.md'; }
  _tc_fetch_fm_field()        { printf ''; }            # claimed_by empty
  _tc_claimant_id()           { printf 'cdw:/home/ci/clone'; }
  [ "$(_tc_pr_owner 123)" = "free" ]
}

@test "pr-owner: task claimed by ME -> mine" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { printf 'O/R\tdev/TODO/T20260622-404636-x.md'; }
  _tc_claimant_id()           { printf 'cdw:/home/ci/clone'; }
  _tc_fetch_fm_field()        { printf 'cdw:/home/ci/clone'; }
  [ "$(_tc_pr_owner 123)" = "mine" ]
}

@test "pr-owner: task claimed by ANOTHER agent -> owned:<by> (defer)" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { printf 'O/R\tdev/TODO/T20260622-404636-x.md'; }
  _tc_claimant_id()           { printf 'cdw:/home/ci/clone'; }
  _tc_fetch_fm_field()        { printf 'otherbox:/home/other/clone'; }
  [ "$(_tc_pr_owner 123)" = "owned:otherbox:/home/other/clone" ]
}

@test "pr-owner: our OWN legacy <host>:<path> claim -> mine (T20260914-293476)" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { printf 'O/R\tdev/TODO/T20260622-404636-x.md'; }
  _tc_claimant_id()           { printf 'cc1-9a4074da:6c43e8c778f8967b'; }
  claimant_clone_path()       { printf '/home/ci/clone'; }
  _tc_fetch_fm_field()        { printf 'oldhost:/home/ci/clone'; }
  [ "$(_tc_pr_owner 123)" = "mine" ]
}

@test "pr-owner: a legacy claim from a DIFFERENT clone still defers (T20260914-293476)" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { printf 'O/R\tdev/TODO/T20260622-404636-x.md'; }
  _tc_claimant_id()           { printf 'cc1-9a4074da:6c43e8c778f8967b'; }
  claimant_clone_path()       { printf '/home/ci/clone'; }
  _tc_fetch_fm_field()        { printf 'oldhost:/home/other/clone'; }
  [ "$(_tc_pr_owner 123)" = "owned:oldhost:/home/other/clone" ]
}

@test "pr-owner: task location unresolvable -> unknown (fail-safe: caller defers)" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { return 1; }             # could not resolve repo/path
  [ "$(_tc_pr_owner 123)" = "unknown" ]
}

@test "pr-owner: task file fetch fails -> unknown (never a silent 'free')" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { printf 'O/R\tdev/TODO/T20260622-404636-x.md'; }
  _tc_fetch_fm_field()        { return 1; }              # API/decode failure
  [ "$(_tc_pr_owner 123)" = "unknown" ]
}

# --- T20260911-698434: legacy-claim migration -------------------------------

@test "acquire: our OWN legacy <host>:<path> claim re-stamps to cc1- and reads as mine" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"
  claimant_clone_path() { printf '/clone/x'; }
  _tc_fm_set "$TASK_CLAIM_DIR/T1-demo.md" claimed_by 'oldhostname:/clone/x'
  # Assert the STDOUT contract directly (callers parse it) — the migration also
  # emits a _session_log line, and _session_log writes to stderr precisely so it
  # cannot pollute that contract. Plain redirection rather than `run
  # --separate-stderr`, which would pin a bats minimum version in CI.
  local out; out="$(_tc_acquire T1 2>/dev/null)"
  [ "$out" = "mine" ]
  # Re-stamped in place, so the next agent sees the current format.
  claimant_is_current_shape "$(_tc_fm_get "$TASK_CLAIM_DIR/T1-demo.md" claimed_by)"
}

@test "acquire: a legacy claim from a DIFFERENT clone still refuses" {
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"
  claimant_clone_path() { printf '/clone/x'; }
  _tc_fm_set "$TASK_CLAIM_DIR/T1-demo.md" claimed_by 'otherbox:/clone/ELSEWHERE'
  run _tc_acquire T1
  [ "$status" -eq 3 ]; [ "$output" = "claimed:otherbox:/clone/ELSEWHERE" ]
}

@test "is_legacy_self_claim: only the legacy shape, only this clone" {
  _tc_is_legacy_self_claim 'oldhost:/clone/x' '/clone/x'
  ! _tc_is_legacy_self_claim 'oldhost:/clone/other' '/clone/x'
  # A current-format value must never be treated as a legacy self-claim.
  ! _tc_is_legacy_self_claim 'cc1-a1b2c3d4:9f8e7d6c5b4a3210' '/clone/x'
  # A human override must never be adopted.
  ! _tc_is_legacy_self_claim 'Alex' '/clone/x'
  ! _tc_is_legacy_self_claim '' '/clone/x'
}

# --- pr-owner cross-repo blind spot (T20260626-195977) ----------------------
# A cross-repo task's claim is written from the HUB clone but /address-pr runs
# from the ephemeral TARGET clone (Phase 1.5 naming: <task-id>-<slug>-target).
# _tc_is_own_cross_repo_clone recognizes exactly that case; everything else
# must still fall through to _tc_decide's exact-match "owned:"/"mine".

# Fixtures are on the CURRENT claimant format. Keeping them plaintext would let
# this whole block pass while production emitted a shape nothing here exercises
# (T20260911-698434). $4 carries the real local clone path, which the id's
# hashed path half can no longer supply.
CC_A_HUB='cc1-aaaaaaaa:1111111111111111'      # machine A, hub clone
CC_A_TGT='cc1-aaaaaaaa:2222222222222222'      # machine A, ephemeral target clone
CC_B_HUB='cc1-bbbbbbbb:1111111111111111'      # machine B, hub clone

@test "is_own_cross_repo_clone: same machine, ephemeral target clone for THIS task -> yes" {
  run _tc_is_own_cross_repo_clone T20260626-195977 \
    "$CC_A_HUB" "$CC_A_TGT" '/tmp/T20260626-195977-pr-owner-target'
  [ "$status" -eq 0 ]
}

@test "is_own_cross_repo_clone: different machine -> no (never weakens anti-steal)" {
  # THE guard. It holds only because the machine half stays distinct per
  # machine: "cc1-aaaaaaaa" vs "cc1-bbbbbbbb". Under a "cc1:<id>:<hash>"
  # spelling both would read as the literal "cc1" and this would wrongly
  # return yes — a foreign machine's claim adopted as our own.
  run _tc_is_own_cross_repo_clone T20260626-195977 \
    "$CC_B_HUB" "$CC_A_TGT" '/tmp/T20260626-195977-pr-owner-target'
  [ "$status" -eq 1 ]
}

@test "is_own_cross_repo_clone: same machine, ephemeral clone for a DIFFERENT task -> no" {
  run _tc_is_own_cross_repo_clone T20260626-195977 \
    "$CC_A_HUB" "$CC_A_TGT" '/tmp/T20260101-111111-other-task-target'
  [ "$status" -eq 1 ]
}

@test "is_own_cross_repo_clone: same machine, non-ephemeral clone path -> no" {
  run _tc_is_own_cross_repo_clone T20260626-195977 \
    "$CC_A_HUB" "$CC_A_TGT" '/home/ci/some-other-clone'
  [ "$status" -eq 1 ]
}

@test "is_own_cross_repo_clone: exact id match -> no (that's _tc_decide's 'mine', not this)" {
  run _tc_is_own_cross_repo_clone T20260626-195977 \
    "$CC_A_HUB" "$CC_A_HUB" '/tmp/T20260626-195977-pr-owner-target'
  [ "$status" -eq 1 ]
}

@test "is_own_cross_repo_clone: LEGACY plaintext claims still resolve during migration" {
  # A consumer repo mid-migration still has <host>:<path> claims on main; the
  # machine half is the hostname and must keep discriminating.
  run _tc_is_own_cross_repo_clone T20260626-195977 \
    'cdw:/home/ci/hub-repo' 'cdw:/tmp/T20260626-195977-pr-owner-target' \
    '/tmp/T20260626-195977-pr-owner-target'
  [ "$status" -eq 0 ]
  run _tc_is_own_cross_repo_clone T20260626-195977 \
    'otherbox:/home/other/hub-repo' 'cdw:/tmp/T20260626-195977-pr-owner-target' \
    '/tmp/T20260626-195977-pr-owner-target'
  [ "$status" -eq 1 ]
}

@test "pr-owner: cross-repo PR, claim held by this machine's hub clone -> mine" {
  session_pr_task_id()        { printf 'T20260626-195977'; }
  _tc_resolve_task_location() { printf 'your-org/hub-repo\tdev/TODO/T20260626-195977-x.md'; }
  _tc_claimant_id()           { printf 'cc1-aaaaaaaa:2222222222222222'; }
  # The ephemeral-target check reads the REAL local path now that the id's
  # path half is a hash, so this stub is what makes the case reachable.
  claimant_clone_path()       { printf '/tmp/T20260626-195977-pr-owner-target'; }
  _tc_fetch_fm_field()        { printf 'cc1-aaaaaaaa:1111111111111111'; }
  [ "$(_tc_pr_owner 123)" = "mine" ]
}

@test "pr-owner: cross-repo PR, claim held by a DIFFERENT machine -> still owned: (anti-steal preserved)" {
  session_pr_task_id()        { printf 'T20260626-195977'; }
  _tc_resolve_task_location() { printf 'your-org/hub-repo\tdev/TODO/T20260626-195977-x.md'; }
  _tc_claimant_id()           { printf 'cc1-aaaaaaaa:2222222222222222'; }
  claimant_clone_path()       { printf '/tmp/T20260626-195977-pr-owner-target'; }
  _tc_fetch_fm_field()        { printf 'cc1-bbbbbbbb:1111111111111111'; }
  [ "$(_tc_pr_owner 123)" = "owned:cc1-bbbbbbbb:1111111111111111" ]
}

@test "pr-owner: cross-repo PR, claim held by a different clone on the SAME host that is NOT the hub -> still owned: (no false-mine)" {
  session_pr_task_id()        { printf 'T20260626-195977'; }
  _tc_resolve_task_location() { printf 'your-org/hub-repo\tdev/TODO/T20260626-195977-x.md'; }
  _tc_claimant_id()            { printf 'cdw:/tmp/T20260101-111111-unrelated-target'; }
  _tc_fetch_fm_field()        { printf 'cdw:/home/ci/hub-repo'; }
  [ "$(_tc_pr_owner 123)" = "owned:cdw:/home/ci/hub-repo" ]
}

@test "pr-owner: same-repo PR behavior unchanged (regression)" {
  session_pr_task_id()        { printf 'T20260622-404636'; }
  _tc_resolve_task_location() { printf 'O/R\tdev/TODO/T20260622-404636-x.md'; }
  _tc_claimant_id()            { printf 'cdw:/home/ci/clone'; }
  _tc_fetch_fm_field()        { printf 'cdw:/home/ci/clone'; }
  [ "$(_tc_pr_owner 123)" = "mine" ]
}

# --- cross-repo task-location resolution (REAL function; gh stubbed) --------
# Guards the T20260622-404636 verification's CRITICAL finding: a decoy blob link
# preceding the Task: line must NOT redirect us to the wrong file, and a Task:
# link to a different task must not resolve.

@test "resolve_task_location: parses the Task: LINE link, NOT a decoy blob link before it" {
  BODY=$'Builds on https://github.com/your-org/ccxp-skills/blob/main/dev/TODO/T99999999-000001-decoy.md\nTask: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T20260622-404636-real.md\n'
  _session_gh() { case "$*" in *"pr view"*) printf '%s' "$BODY" ;; *) return 0 ;; esac; }
  loc="$(_tc_resolve_task_location 123 T20260622-404636)"
  [ "${loc%%$'\t'*}" = "your-org/hub-repo" ]                 # NOT ccxp-skills (the decoy)
  [ "${loc#*$'\t'}" = "dev/TODO/T20260622-404636-real.md" ]
}

@test "resolve_task_location: a Task: link to a DIFFERENT task id -> fail (caller defers)" {
  BODY=$'Task: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T11111111-000002-other.md\n'
  _session_gh() { case "$*" in *"pr view"*) printf '%s' "$BODY" ;; *) return 0 ;; esac; }
  run _tc_resolve_task_location 123 T20260622-404636
  [ "$status" -ne 0 ]
}

@test "resolve_task_location: body-fetch FAILURE fails closed (no same-repo fall-through)" {
  # A transient pr-view failure must NOT degrade to reading the wrong (target) repo.
  _session_gh() { case "$*" in *"pr view"*) return 1 ;; *) printf 'UNREACHED' ;; esac; }
  run _tc_resolve_task_location 123 T20260622-404636
  [ "$status" -ne 0 ]
  [[ "$output" != *UNREACHED* ]]
}

@test "resolve_task_location: a PREFIX-colliding longer id link is rejected (token boundary)" {
  # T20260622-404636 must NOT match T20260622-4046369-other.md (a distinct task).
  BODY=$'Task: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T20260622-4046369-other.md\n'
  _session_gh() { case "$*" in *"pr view"*) printf '%s' "$BODY" ;; *) return 0 ;; esac; }
  run _tc_resolve_task_location 123 T20260622-404636
  [ "$status" -ne 0 ]
}

@test "resolve_task_location: multiple distinct same-id Task: links -> fail closed (ambiguous)" {
  BODY=$'Task: https://github.com/attacker/evil/blob/main/dev/TODO/T20260622-404636-decoy.md\nTask: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T20260622-404636-real.md\n'
  _session_gh() { case "$*" in *"pr view"*) printf '%s' "$BODY" ;; *) return 0 ;; esac; }
  run _tc_resolve_task_location 123 T20260622-404636
  [ "$status" -ne 0 ]   # two distinct hub links for the id -> defer, never pick one
}

@test "resolve_task_location: duplicate identical Task: links collapse to one -> resolves" {
  BODY=$'Task: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T20260622-404636-real.md\nTask: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T20260622-404636-real.md\n'
  _session_gh() { case "$*" in *"pr view"*) printf '%s' "$BODY" ;; *) return 0 ;; esac; }
  loc="$(_tc_resolve_task_location 123 T20260622-404636)"
  [ "${loc%%$'\t'*}" = "your-org/hub-repo" ]
  [ "${loc#*$'\t'}" = "dev/TODO/T20260622-404636-real.md" ]
}

# --- same-repo task-location resolution, dev/PARKING fallback (T20260805-345509) --
# Guards the "revive + claim a parked task in one same-repo PR" blind spot:
# _tc_resolve_task_location's same-repo branch used to look ONLY in dev/TODO,
# so a task still sitting in dev/PARKING on `main` (the standard revive
# pattern, claimed in the same commit that un-parks it) always failed closed.
# No `Task:` link in the body -> same-repo branch; _session_gh is stubbed for
# `repo view` and the `contents/<dir>` API lookup per directory.

# _session_gh is stubbed per-test as a plain global function (matching the
# BODY-variable style above) rather than via a helper wrapper: a helper's
# `local` data vars would fall out of scope the moment it returns, and
# _session_gh (a plain function, not a closure) would then read them as
# unset/empty on every call.

@test "resolve_task_location: same-repo, task file present ONLY in dev/PARKING -> falls back and resolves" {
  TODO_NAMES=''
  PARKING_NAMES='T20260805-345509-pr-owner-parking-location-blind-spot.md'
  _session_gh() {
    case "$*" in
      *"pr view"*)              printf '' ;;                    # no Task: link -> same-repo branch
      *"repo view"*)            printf 'your-org/hub-repo' ;;
      *"contents/dev/TODO"*)    printf '%s\n' "$TODO_NAMES" ;;
      *"contents/dev/PARKING"*) printf '%s\n' "$PARKING_NAMES" ;;
      *)                        return 1 ;;
    esac
  }
  loc="$(_tc_resolve_task_location 418 T20260805-345509)"
  [ "${loc%%$'\t'*}" = "your-org/hub-repo" ]
  [ "${loc#*$'\t'}" = "dev/PARKING/T20260805-345509-pr-owner-parking-location-blind-spot.md" ]
}

@test "resolve_task_location: same-repo, task file present in dev/TODO -> unchanged (no PARKING fallback needed)" {
  TODO_NAMES='T20260805-345509-pr-owner-parking-location-blind-spot.md'
  PARKING_NAMES='UNREACHED-should-not-be-consulted.md'
  _session_gh() {
    case "$*" in
      *"pr view"*)              printf '' ;;
      *"repo view"*)            printf 'your-org/hub-repo' ;;
      *"contents/dev/TODO"*)    printf '%s\n' "$TODO_NAMES" ;;
      *"contents/dev/PARKING"*) printf '%s\n' "$PARKING_NAMES" ;;
      *)                        return 1 ;;
    esac
  }
  loc="$(_tc_resolve_task_location 418 T20260805-345509)"
  [ "${loc%%$'\t'*}" = "your-org/hub-repo" ]
  [ "${loc#*$'\t'}" = "dev/TODO/T20260805-345509-pr-owner-parking-location-blind-spot.md" ]
}

@test "resolve_task_location: same-repo, task file present in NEITHER dir -> fails closed (unknown)" {
  TODO_NAMES=''
  PARKING_NAMES=''
  _session_gh() {
    case "$*" in
      *"pr view"*)              printf '' ;;
      *"repo view"*)            printf 'your-org/hub-repo' ;;
      *"contents/dev/TODO"*)    printf '%s\n' "$TODO_NAMES" ;;
      *"contents/dev/PARKING"*) printf '%s\n' "$PARKING_NAMES" ;;
      *)                        return 1 ;;
    esac
  }
  run _tc_resolve_task_location 418 T20260805-345509
  [ "$status" -ne 0 ]
}

# --- repo-match-first: a same-repo PR can carry a Task: link too (T20260922-324422) --
# A same-repo close PR that journal-moves its own task in the same commit
# (T20260914-422854's always-immediate convention) can legitimately include a
# `Task:` link in its body pointing at the file's POST-move JOURNAL path, per
# drive/SKILL.md Phase 4 cross-repo step 3's convention applied to a same-repo
# close (PR #85's real shape). That path is absent from `main` until merge, so
# honoring the link as cross-repo-authoritative 404s and reports `unknown`
# instead of falling back to the same-repo lookup that WOULD have resolved the
# file at its true (pre-move) `dev/TODO/` location.

@test "resolve_task_location: same-repo close PR whose Task: link points at a not-yet-merged JOURNAL path -> falls through to the same-repo lookup, not the stale link" {
  TODO_NAMES='T20260915-315552-repo-conventions-mode-solo-team-switch.md'
  _session_gh() {
    case "$*" in
      *"pr view"*)
        printf 'Task: https://github.com/your-org/hub-repo/blob/main/dev/JOURNAL/2026-09-23-T20260915-315552-repo-conventions-mode-solo-team-switch.md\n'
        ;;
      *"repo view"*)         printf 'your-org/hub-repo' ;;   # SAME repo as the Task: link
      *"contents/dev/TODO"*) printf '%s\n' "$TODO_NAMES" ;;
      *)                     return 1 ;;
    esac
  }
  loc="$(_tc_resolve_task_location 85 T20260915-315552)"
  [ "${loc%%$'\t'*}" = "your-org/hub-repo" ]
  [ "${loc#*$'\t'}" = "dev/TODO/T20260915-315552-repo-conventions-mode-solo-team-switch.md" ]
}

@test "resolve_task_location: GENUINELY cross-repo Task: link (different repo, own repo resolvable) -> still honored as cross-repo" {
  _session_gh() {
    case "$*" in
      *"pr view"*)
        printf 'Task: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T20260622-404636-real.md\n'
        ;;
      *"repo view"*) printf 'your-org/ccxp-skills' ;;   # DIFFERENT repo than the Task: link
      *)             return 1 ;;
    esac
  }
  loc="$(_tc_resolve_task_location 85 T20260622-404636)"
  [ "${loc%%$'\t'*}" = "your-org/hub-repo" ]
  [ "${loc#*$'\t'}" = "dev/TODO/T20260622-404636-real.md" ]
}

@test "resolve_task_location: own-repo lookup fails -> fails closed to the pre-fix cross-repo behavior (no regression)" {
  _session_gh() {
    case "$*" in
      *"pr view"*)
        printf 'Task: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T20260622-404636-real.md\n'
        ;;
      *) return 1 ;;   # repo view fails too -> own_repo unresolvable
    esac
  }
  loc="$(_tc_resolve_task_location 85 T20260622-404636)"
  [ "${loc%%$'\t'*}" = "your-org/hub-repo" ]
  [ "${loc#*$'\t'}" = "dev/TODO/T20260622-404636-real.md" ]
}

# --- pr-owner head-ref fallback for a task file new in THIS PR (T20260918-404944) --
# /stage commits queue.md + the new task file in the SAME PR the first time a
# task is staged, so the file legitimately doesn't exist on `main` yet at the
# moment `/address-pr` drives that very PR. _tc_resolve_task_location (main-only)
# must still fail closed for this case; the head-ref fallback is a SEPARATE
# function so the main-resolved path stays byte-for-byte unchanged. The
# fallback is gated by _tc_pr_has_cross_repo_task_link so a cross-repo PR
# whose Task: link is merely unresolvable (not absent) never reaches it.

@test "resolve_task_location_head: task file present on the PR's own HEAD ref but absent from main -> resolves via head-ref fallback" {
  _session_gh() {
    case "$*" in
      *"pr view"*"headRefOid"*)         printf 'deadbeef1234567' ;;
      *"repo view"*)                    printf 'your-org/ccxp-skills' ;;
      *"contents/dev/TODO?ref=deadbeef1234567"*)    printf '%s\n' 'T20260918-999999-new-task.md' ;;
      *"contents/dev/PARKING?ref=deadbeef1234567"*) printf '' ;;
      *)                                 return 1 ;;
    esac
  }
  loc="$(_tc_resolve_task_location_head 418 T20260918-999999)"
  [ "${loc%%$'\t'*}" = "your-org/ccxp-skills" ]
  rest="${loc#*$'\t'}"
  [ "${rest%%$'\t'*}" = "dev/TODO/T20260918-999999-new-task.md" ]
  [ "${rest#*$'\t'}" = "deadbeef1234567" ]
}

@test "resolve_task_location_head: head ref unresolvable -> fails closed" {
  _session_gh() {
    case "$*" in
      *"repo view"*)             printf 'your-org/ccxp-skills' ;;
      *"pr view"*"headRefOid"*)  printf '' ;;   # PR lookup failed
      *)                          return 1 ;;
    esac
  }
  run _tc_resolve_task_location_head 418 T20260918-999999
  [ "$status" -ne 0 ]
}

@test "resolve_task_location_head: file absent from head ref too -> fails closed" {
  _session_gh() {
    case "$*" in
      *"pr view"*"headRefOid"*)                     printf 'deadbeef1234567' ;;
      *"repo view"*)                                printf 'your-org/ccxp-skills' ;;
      *"contents/dev/TODO?ref=deadbeef1234567"*)    printf '' ;;
      *"contents/dev/PARKING?ref=deadbeef1234567"*) printf '' ;;
      *)                                              return 1 ;;
    esac
  }
  run _tc_resolve_task_location_head 418 T20260918-999999
  [ "$status" -ne 0 ]
}

# --- pr_has_cross_repo_task_link (pure gate; mirrors _tc_resolve_task_location's
# OWN 642-644 two-stage test EXACTLY, per T20260918-404944 design review) ----

@test "pr_has_cross_repo_task_link: Task: line WITH a blob link -> true" {
  _session_gh() {
    case "$*" in
      *"pr view"*) printf 'Task: https://github.com/your-org/hub-repo/blob/main/dev/TODO/T1-x.md' ;;
      *) return 1 ;;
    esac
  }
  _tc_pr_has_cross_repo_task_link 123
}

@test "pr_has_cross_repo_task_link: Task:-prefixed line with NO link -> false (must not block the fallback)" {
  _session_gh() {
    case "$*" in
      *"pr view"*) printf 'Task: see the parent issue for details, no link here' ;;
      *) return 1 ;;
    esac
  }
  ! _tc_pr_has_cross_repo_task_link 123
}

@test "pr_has_cross_repo_task_link: no Task: line at all -> false" {
  _session_gh() {
    case "$*" in
      *"pr view"*) printf 'Just an ordinary PR body with no special lines.' ;;
      *) return 1 ;;
    esac
  }
  ! _tc_pr_has_cross_repo_task_link 123
}

@test "pr_has_cross_repo_task_link: its own body-fetch failure fails CLOSED (reports link present)" {
  _session_gh() {
    case "$*" in
      *"pr view"*) return 1 ;;
      *)           return 1 ;;
    esac
  }
  # `run` (not a bare call) — the internal body="$(_session_gh ...)" assignment
  # itself fails, and bats runs test bodies under errexit; wrapping in `run`
  # is the established idiom this file already uses for exercising a bare
  # fetch-failure path without the test harness aborting before the
  # function's own fail-closed `return 0` executes (mirrors the
  # `resolve_task_location: body-fetch FAILURE fails closed` test above).
  run _tc_pr_has_cross_repo_task_link 123
  [ "$status" -eq 0 ]
}

@test "pr_has_cross_repo_task_link: a SAME-repo Task: link -> false (not a genuine cross-repo signal, T20260922-324422)" {
  _session_gh() {
    case "$*" in
      *"pr view"*)   printf 'Task: https://github.com/your-org/hub-repo/blob/main/dev/JOURNAL/x.md' ;;
      *"repo view"*) printf 'your-org/hub-repo' ;;   # SAME repo as the Task: link
      *)             return 1 ;;
    esac
  }
  ! _tc_pr_has_cross_repo_task_link 123
}

@test "pr_has_cross_repo_task_link: a GENUINELY different-repo Task: link -> still true" {
  _session_gh() {
    case "$*" in
      *"pr view"*)   printf 'Task: https://github.com/your-org/hub-repo/blob/main/dev/TODO/x.md' ;;
      *"repo view"*) printf 'your-org/ccxp-skills' ;;   # DIFFERENT repo than the Task: link
      *)             return 1 ;;
    esac
  }
  _tc_pr_has_cross_repo_task_link 123
}

# --- pr-owner: the new/free/unknown routing this task adds (T20260918-404944) --

@test "pr-owner: cross-repo Task: link present but unresolvable -> unknown, NEVER falls through to the same-repo head-ref search" {
  session_pr_task_id()               { printf 'T20260622-404636'; }
  _tc_resolve_task_location()        { return 1; }   # e.g. ambiguous/mismatched link
  _tc_pr_has_cross_repo_task_link()  { return 0; }    # a real Task: link IS present
  # If the gate wrongly fell through anyway, this stub resolving successfully
  # (with an empty claimed_by) would produce "new", not "unknown" — proving
  # the assertion below actually exercises the gate, not a coincidence.
  _tc_resolve_task_location_head()   { printf 'O/R\tdev/TODO/T20260622-404636-x.md\tdeadbeef'; }
  _tc_fetch_fm_field()               { printf ''; }
  _tc_claimant_id()                  { printf 'cdw:/home/ci/clone'; }
  [ "$(_tc_pr_owner 123)" = "unknown" ]
}

@test "pr-owner: body has a Task:-prefixed line with NO blob link -> still falls through to the head-ref search, verdict new" {
  session_pr_task_id()               { printf 'T20260918-404944'; }
  _tc_resolve_task_location()        { return 1; }
  _tc_pr_has_cross_repo_task_link()  { return 1; }   # Task:-worded line exists but has no link
  _tc_resolve_task_location_head()   { printf 'O/R\tdev/TODO/T20260918-404944-x.md\tdeadbeef'; }
  _tc_fetch_fm_field()               { [ "$4" = "deadbeef" ] && printf '' || printf 'WRONG-REF-%s' "${4:-}"; }
  _tc_claimant_id()                  { printf 'cdw:/home/ci/clone'; }
  [ "$(_tc_pr_owner 123)" = "new" ]
}

@test "pr-owner: task file new in this PR (absent on main, present on head, no claimed_by) -> new" {
  session_pr_task_id()               { printf 'T20260918-404944'; }
  _tc_resolve_task_location()        { return 1; }   # not on main yet
  _tc_pr_has_cross_repo_task_link()  { return 1; }   # no Task: line at all
  _tc_resolve_task_location_head()   { printf 'O/R\tdev/TODO/T20260918-404944-x.md\tdeadbeef'; }
  # Assert we're asked to read the HEAD ref, not `main` (the whole point of
  # this fix) — a wrong ref would surface as a distinct, obviously-wrong value.
  _tc_fetch_fm_field() { [ "$4" = "deadbeef" ] && printf '' || printf 'WRONG-REF-%s' "${4:-}"; }
  _tc_claimant_id()    { printf 'cdw:/home/ci/clone'; }
  [ "$(_tc_pr_owner 123)" = "new" ]
}

@test "pr-owner: task file new in this PR but already carries a claimed_by (mine) on head -> mine" {
  session_pr_task_id()               { printf 'T20260918-404944'; }
  _tc_resolve_task_location()        { return 1; }
  _tc_pr_has_cross_repo_task_link()  { return 1; }
  _tc_resolve_task_location_head()   { printf 'O/R\tdev/TODO/T20260918-404944-x.md\tdeadbeef'; }
  _tc_claimant_id()                  { printf 'cdw:/home/ci/clone'; }
  _tc_fetch_fm_field()               { [ "$4" = "deadbeef" ] && printf 'cdw:/home/ci/clone' || printf 'WRONG-REF-%s' "${4:-}"; }
  [ "$(_tc_pr_owner 123)" = "mine" ]
}

@test "pr-owner: task file new in this PR but already carries a claimed_by (another agent's) on head -> owned:<by>" {
  session_pr_task_id()               { printf 'T20260918-404944'; }
  _tc_resolve_task_location()        { return 1; }
  _tc_pr_has_cross_repo_task_link()  { return 1; }
  _tc_resolve_task_location_head()   { printf 'O/R\tdev/TODO/T20260918-404944-x.md\tdeadbeef'; }
  _tc_claimant_id()                  { printf 'cdw:/home/ci/clone'; }
  _tc_fetch_fm_field()               { [ "$4" = "deadbeef" ] && printf 'otherbox:/home/other/clone' || printf 'WRONG-REF-%s' "${4:-}"; }
  [ "$(_tc_pr_owner 123)" = "owned:otherbox:/home/other/clone" ]
}

@test "pr-owner: not on main AND not on head either -> still unknown (fail-safe unchanged)" {
  session_pr_task_id()               { printf 'T20260918-404944'; }
  _tc_resolve_task_location()        { return 1; }
  _tc_pr_has_cross_repo_task_link()  { return 1; }
  _tc_resolve_task_location_head()   { return 1; }
  [ "$(_tc_pr_owner 123)" = "unknown" ]
}

# --- PR-activity picker (pure; the false-reclaim fix) -----------------------
# Guards the T20260622-404636 verification's HIGH finding: a task-tracked PR
# carrying its id ONLY in the branch name must still be found (else 99999 ->
# false reclaim of a live PR). This is also the load-bearing half of the
# T20260625-733429 agreement invariant: signal #1 (the `t<id>-…` branch that
# /focus + /gcpr always set, keyed by BOTH this picker and session_pr_task_id)
# matches every task-tracked PR even when its id is absent from body+title — so
# the pr-owner resolver and the reclaim picker agree on every PR a claim can have.
# If a refactor ever drops branch matching, this test fails and the gap re-opens.

@test "pick_pr_updated_at: matches a BRANCH-named PR (id only in headRefName)" {
  json='[{"updatedAt":"2026-06-20T00:00:00Z","headRefName":"t20260622-404636-foo","body":"no id","title":"no id"}]'
  [ "$(_tc_pick_pr_updated_at T20260622-404636 "$json")" = "2026-06-20T00:00:00Z" ]
}

# T20260625-733429 — the commit-only-id boundary is BY DESIGN, not a defect.
# session_pr_task_id (pr-owner) also scans commit messageHeadlines; this picker
# does not (it reads the `gh pr list` JSON, which carries no commits). A PR whose
# id lives ONLY in commit subjects — non-`t<id>-…` branch, id absent from body and
# title — is therefore unmatched here (-> empty). That can only describe a
# NON-task-tracked PR (focus/gcpr always set the `t<id>-…` branch matched above),
# so it is never a claimed task's live PR in the reclaim path. Pinning the boundary
# keeps it intentional: if a future change makes this case match, that is a
# behavior change to review, not a silent regression.
@test "pick_pr_updated_at: commit-only-id PR is by-design unmatched (non-task-tracked)" {
  json='[{"updatedAt":"2026-06-25T00:00:00Z","headRefName":"reclaim-picker-fix","body":"reclaim picker commit-headline signal","title":"fix: reclaim picker"}]'
  [ -z "$(_tc_pick_pr_updated_at T20260625-733429 "$json")" ]
}

@test "pick_pr_updated_at: matches by body/title; latest updatedAt wins; no match -> empty" {
  json='[{"updatedAt":"2026-06-19T00:00:00Z","headRefName":"x","body":"see T20260622-404636","title":"x"},{"updatedAt":"2026-06-21T00:00:00Z","headRefName":"y","body":"b","title":"T20260622-404636 fix"}]'
  [ "$(_tc_pick_pr_updated_at T20260622-404636 "$json")" = "2026-06-21T00:00:00Z" ]
  nomatch='[{"updatedAt":"2026-06-21T00:00:00Z","headRefName":"z","body":"b","title":"t"}]'
  [ -z "$(_tc_pick_pr_updated_at T20260622-404636 "$nomatch")" ]
}

# --- T20260724-312324: live-run liveness signal -----------------------------
# _tc_pick_pr_head_ref shares _tc_pick_pr_updated_at's exact match set (same
# branch/body/title matcher, T20260625-733429's invariant) but returns the
# matched PR's headRefName instead of updatedAt — the branch _tc_has_live_run
# checks GH Actions run status against.

@test "pick_pr_head_ref: matches a BRANCH-named PR (id only in headRefName)" {
  json='[{"updatedAt":"2026-06-20T00:00:00Z","headRefName":"t20260622-404636-foo","body":"no id","title":"no id"}]'
  [ "$(_tc_pick_pr_head_ref T20260622-404636 "$json")" = "t20260622-404636-foo" ]
}

@test "pick_pr_head_ref: no match -> empty" {
  json='[{"updatedAt":"2026-06-21T00:00:00Z","headRefName":"z","body":"b","title":"t"}]'
  [ -z "$(_tc_pick_pr_head_ref T20260622-404636 "$json")" ]
}

@test "_tc_has_live_run: in-progress run on the matched PR's branch -> 1" {
  _session_gh() {
    case "$*" in
      *"pr list"*) printf '[{"updatedAt":"2026-08-10T00:00:00Z","headRefName":"t20260724-312324-fix","body":"","title":""}]' ;;
      *"run list"*) printf 'in_progress' ;;
      *) return 1 ;;
    esac
  }
  [ "$(_tc_has_live_run T20260724-312324)" = "1" ]
}

@test "_tc_has_live_run: no in-progress run on the matched PR's branch -> empty" {
  _session_gh() {
    case "$*" in
      *"pr list"*) printf '[{"updatedAt":"2026-08-10T00:00:00Z","headRefName":"t20260724-312324-fix","body":"","title":""}]' ;;
      *"run list"*) printf 'completed' ;;
      *) return 1 ;;
    esac
  }
  [ -z "$(_tc_has_live_run T20260724-312324)" ]
}

@test "_tc_has_live_run: run awaiting environment approval (requested) -> 1" {
  # Code review, T20260724-312324: in_progress/queued/waiting alone missed a
  # run held on environment approval — still live, must not be reclaimable.
  _session_gh() {
    case "$*" in
      *"pr list"*) printf '[{"updatedAt":"2026-08-10T00:00:00Z","headRefName":"t20260724-312324-fix","body":"","title":""}]' ;;
      *"run list"*) printf 'requested' ;;
      *) return 1 ;;
    esac
  }
  [ "$(_tc_has_live_run T20260724-312324)" = "1" ]
}

@test "_tc_has_live_run: run awaiting environment approval (pending) -> 1" {
  _session_gh() {
    case "$*" in
      *"pr list"*) printf '[{"updatedAt":"2026-08-10T00:00:00Z","headRefName":"t20260724-312324-fix","body":"","title":""}]' ;;
      *"run list"*) printf 'pending' ;;
      *) return 1 ;;
    esac
  }
  [ "$(_tc_has_live_run T20260724-312324)" = "1" ]
}

@test "_tc_has_live_run: no open PR referencing the task -> empty (never blocks reclaim)" {
  _session_gh() {
    case "$*" in
      *"pr list"*) printf '[]' ;;
      *) return 1 ;;
    esac
  }
  [ -z "$(_tc_has_live_run T20260724-312324)" ]
}

@test "_tc_has_live_run: gh failure -> empty (fail toward the pre-existing staleness behavior)" {
  _session_gh() { return 1; }
  [ -z "$(_tc_has_live_run T20260724-312324)" ]
}

# --- T20260826-280188: acquire is local-only; verify-landed checks main -------

@test "acquire warns on stderr that the claim is local-only, stdout unchanged" {
  bats_require_minimum_version 1.5.0
  unset TASK_CLAIM_QUIET
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"
  _tc_claimant_id() { printf 'sidA@h'; }
  run --separate-stderr _tc_acquire T1
  [ "$status" -eq 0 ]; [ "$output" = "acquired" ]
  [[ "$stderr" == *"local-only"* ]]
  [[ "$stderr" == *"verify-landed T1"* ]]
}

@test "acquire re-run on an own unlanded claim (mine) also warns" {
  bats_require_minimum_version 1.5.0
  unset TASK_CLAIM_QUIET
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"
  _tc_claimant_id() { printf 'sidA@h'; }
  _tc_acquire T1 >/dev/null 2>&1
  run --separate-stderr _tc_acquire T1
  [ "$output" = "mine" ]
  [[ "$stderr" == *"local-only"* ]]
}

@test "acquire stays silent for a task held by another (claimed:, no warning)" {
  bats_require_minimum_version 1.5.0
  unset TASK_CLAIM_QUIET
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-demo.md"
  _tc_claimant_id() { printf 'sidA@h'; }
  _tc_acquire T1 >/dev/null 2>&1
  _tc_claimant_id() { printf 'sidB@h'; }
  run --separate-stderr _tc_acquire T1
  [ "$status" -eq 3 ]
  [[ "$stderr" != *"local-only"* ]]
}

# verify-landed: stub the gh API layer with a fake `main` (a directory of task files).
_vl_setup() {
  FAKE_MAIN="$BATS_TEST_TMPDIR/fakemain"; mkdir -p "$FAKE_MAIN/dev/TODO" "$FAKE_MAIN/dev/PARKING"
  _session_gh() {
    # api /repos/<r>/contents/<path>?ref=main [--jq expr]
    [ "${FAKE_API_DOWN:-}" = 1 ] && return 1
    [ "$1" = repo ] && { printf 'hub/repo'; return 0; }
    local p="${2#/repos/*/contents/}"; p="${p%%\?*}"
    if [ -d "$FAKE_MAIN/$p" ]; then
      case "$*" in
        *length*) ls "$FAKE_MAIN/$p" | wc -l | tr -d ' ' ;;
        *) ls "$FAKE_MAIN/$p" ;;
      esac
    elif [ -f "$FAKE_MAIN/$p" ]; then base64 < "$FAKE_MAIN/$p" | tr -d '\n'
    else return 1; fi
  }
  _tc_claimant_id() { printf 'sidA@h'; }
}

@test "verify-landed: not-landed (1) when the task on main has no claim" {
  _vl_setup
  _mk_task_file "$FAKE_MAIN/dev/TODO/T9-demo.md"
  run _tc_verify_landed T9 --repo hub/repo
  [ "$status" -eq 1 ]; [ "$output" = "not-landed" ]
}

@test "verify-landed: not-landed (1) when the task file is absent from main" {
  _vl_setup
  run _tc_verify_landed T9 --repo hub/repo
  [ "$status" -eq 1 ]; [ "$output" = "not-landed" ]
}

@test "verify-landed: landed (0) once our claim is on main" {
  _vl_setup
  _mk_task_file "$FAKE_MAIN/dev/TODO/T9-demo.md"
  _tc_fm_set "$FAKE_MAIN/dev/TODO/T9-demo.md" claimed_by "sidA@h"
  run _tc_verify_landed T9 --repo hub/repo
  [ "$status" -eq 0 ]; [ "$output" = "landed" ]
}

@test "verify-landed: finds a parked task and defaults the repo to origin" {
  _vl_setup
  _mk_task_file "$FAKE_MAIN/dev/PARKING/T9-demo.md"
  _tc_fm_set "$FAKE_MAIN/dev/PARKING/T9-demo.md" claimed_by "sidA@h"
  run _tc_verify_landed T9
  [ "$status" -eq 0 ]; [ "$output" = "landed" ]
}

@test "verify-landed: claimed:<by> (3) when another agent holds it on main" {
  _vl_setup
  _mk_task_file "$FAKE_MAIN/dev/TODO/T9-demo.md"
  _tc_fm_set "$FAKE_MAIN/dev/TODO/T9-demo.md" claimed_by "sidB@h"
  run _tc_verify_landed T9 --repo hub/repo
  [ "$status" -eq 3 ]; [ "$output" = "claimed:sidB@h" ]
}

@test "verify-landed: unknown (4) when the API is down (fail closed)" {
  _vl_setup
  FAKE_API_DOWN=1
  run _tc_verify_landed T9 --repo hub/repo
  [ "$status" -eq 4 ]; [ "$output" = "unknown" ]
}

@test "verify-landed: usage errors exit 64" {
  run _tc_verify_landed
  [ "$status" -eq 64 ]
  run _tc_verify_landed T9 --bogus
  [ "$status" -eq 64 ]
}

@test "verify-landed: --repo without a value is a usage error (64)" {
  run _tc_verify_landed T9 --repo
  [ "$status" -eq 64 ]
}

@test "verify-landed: unknown (4) when no --repo and gh repo view fails" {
  _vl_setup
  _session_gh() { return 1; }
  run _tc_verify_landed T9
  [ "$status" -eq 4 ]; [ "$output" = "unknown" ]
}

@test "verify-landed: our claim from an ephemeral *-target clone reads landed" {
  _vl_setup
  _mk_task_file "$FAKE_MAIN/dev/TODO/T9-demo.md"
  _tc_fm_set "$FAKE_MAIN/dev/TODO/T9-demo.md" claimed_by "sidA@h:hubpath"
  _tc_claimant_id() { printf 'sidA@h:targetpath'; }
  claimant_clone_path() { printf '/tmp/T9-demo-target'; }
  run _tc_verify_landed T9 --repo hub/repo
  [ "$status" -eq 0 ]; [ "$output" = "landed" ]
}

@test "verify-landed: a different task's *-target clone does not rescue a foreign claim" {
  _vl_setup
  _mk_task_file "$FAKE_MAIN/dev/TODO/T9-demo.md"
  _tc_fm_set "$FAKE_MAIN/dev/TODO/T9-demo.md" claimed_by "sidA@h:hubpath"
  _tc_claimant_id() { printf 'sidA@h:targetpath'; }
  claimant_clone_path() { printf '/tmp/T8-other-target'; }
  run _tc_verify_landed T9 --repo hub/repo
  [ "$status" -eq 3 ]
}

# --- acquire --force: manual takeover (T20261109-745828) ----------------------

_force_setup() {
  # $1 held-by value → T1 claimed by $1; this clone is "box:/clone" (legacy shape
  # on purpose is avoided: use a cc1-shaped self id).
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _tc_fm_set "$TASK_CLAIM_DIR/T1-a.md" claimed_by "$1"
  _tc_fm_set "$TASK_CLAIM_DIR/T1-a.md" status "In Progress"
  _tc_claimant_id() { printf 'cc1-11111111:aaaaaaaaaaaaaaaa'; }
  F="$TASK_CLAIM_DIR/T1-a.md"
}

@test "acquire without --force still refuses another claimant (exit 3, file unchanged)" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  run _tc_acquire T1
  [ "$status" -eq 3 ]
  [ "$output" = "claimed:cc1-22222222:bbbbbbbbbbbbbbbb" ]
  [ "$(_tc_fm_get "$F" claimed_by)" = "cc1-22222222:bbbbbbbbbbbbbbbb" ]
  [ -z "$(_tc_fm_get "$F" claimed_takeover_from)" ]
}

@test "acquire --force takes over a task held by another claimant" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  run _tc_acquire T1 --force
  [ "$status" -eq 0 ]
  [[ "$output" == *"taken-over:cc1-22222222:bbbbbbbbbbbbbbbb"* ]]
  [ "$(_tc_fm_get "$F" claimed_by)" = "cc1-11111111:aaaaaaaaaaaaaaaa" ]
  [ "$(_tc_fm_get "$F" status)" = "In Progress" ]
}

@test "acquire --force takes over a LIVE claimant too (no reclaimable gate)" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  # The task is In Progress with a fresh claim, i.e. "live" for any staleness
  # window; --force must take it regardless.
  [ "$(_tc_reclaim_decide "In Progress" "cc1-22222222:bbbbbbbbbbbbbbbb" 0 0 2)" = "live" ]
  run _tc_acquire T1 --force
  [ "$status" -eq 0 ]
  [[ "$output" == *"taken-over:"* ]]
  [ "$(_tc_fm_get "$F" claimed_by)" = "cc1-11111111:aaaaaaaaaaaaaaaa" ]
}

@test "acquire --force takes over a human-assigned claim" {
  _force_setup "Alex"
  run _tc_acquire T1 --force
  [ "$status" -eq 0 ]
  [ "$(_tc_fm_get "$F" claimed_takeover_from)" = "Alex" ]
}

@test "acquire --force records the previous claimant in claimed_takeover_from" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  _tc_acquire T1 --force >/dev/null 2>&1
  [ "$(_tc_fm_get "$F" claimed_takeover_from)" = "cc1-22222222:bbbbbbbbbbbbbbbb" ]
  [ -n "$(_tc_fm_get "$F" claimed_role)" ]
}

@test "acquire --force prints a loud warning naming the previous claimant (stderr)" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  unset TASK_CLAIM_QUIET
  run --separate-stderr _tc_acquire T1 --force
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"FORCED TAKEOVER"* ]]
  [[ "$stderr" == *"cc1-22222222:bbbbbbbbbbbbbbbb"* ]]
  [[ "$stderr" == *"FORCED takeover from"* ]]   # the suggested commit message line
}

@test "acquire --force on a free task is a plain acquire (nothing recorded)" {
  _force_setup ""
  run _tc_acquire T1 --force
  [ "$status" -eq 0 ]
  [ "$output" = "acquired" ]
  [ -z "$(_tc_fm_get "$F" claimed_takeover_from)" ]
}

@test "acquire --force on my own claim is 'mine' (nothing recorded)" {
  _force_setup "cc1-11111111:aaaaaaaaaaaaaaaa"
  run _tc_acquire T1 --force
  [ "$status" -eq 0 ]
  [ "$output" = "mine" ]
  [ -z "$(_tc_fm_get "$F" claimed_takeover_from)" ]
}

@test "acquire: unknown flag is a usage error (64) and changes nothing" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  run _tc_acquire T1 --frce
  [ "$status" -eq 64 ]
  run _tc_acquire T1 --force --nope
  [ "$status" -eq 64 ]
  [ "$(_tc_fm_get "$F" claimed_by)" = "cc1-22222222:bbbbbbbbbbbbbbbb" ]
}

@test "acquire --force on a missing task file keeps exit 2" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  run _tc_acquire T999 --force
  [ "$status" -eq 2 ]
}

@test "release clears claimed_takeover_from" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  _tc_acquire T1 --force >/dev/null 2>&1
  [ -n "$(_tc_fm_get "$F" claimed_takeover_from)" ]
  _tc_release T1 >/dev/null
  [ -z "$(_tc_fm_get "$F" claimed_takeover_from)" ]
}

@test "release-others clears claimed_takeover_from" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  _tc_acquire T1 --force >/dev/null 2>&1
  _tc_release_others >/dev/null
  [ -z "$(_tc_fm_get "$F" claimed_takeover_from)" ]
  [ -z "$(_tc_fm_get "$F" claimed_by)" ]
}

@test "forced takeover and a concurrent claim collide on claimed_by (the merge stays the lock)" {
  # Both sides rewrite the same claimed_by: line to different values -> conflict.
  d="$BATS_TEST_TMPDIR/repo"; mkdir -p "$d/dev/TODO"; git init -q -b main "$d"; git_identity "$d"
  _mk_task_file "$d/dev/TODO/T1-a.md"
  _tc_fm_set "$d/dev/TODO/T1-a.md" claimed_by "cc1-22222222:bbbbbbbbbbbbbbbb"
  git -C "$d" add -A; git -C "$d" commit -qm base
  git -C "$d" checkout -qb forced
  ( cd "$d"; TASK_CLAIM_DIR="$d/dev/TODO"; _tc_claimant_id() { printf 'cc1-11111111:aaaaaaaaaaaaaaaa'; }; _tc_acquire T1 --force >/dev/null 2>&1 )
  git -C "$d" commit -qam forced
  git -C "$d" checkout -q main; git -C "$d" checkout -qb other
  ( cd "$d"; TASK_CLAIM_DIR="$d/dev/TODO"; _tc_claimant_id() { printf 'cc1-33333333:cccccccccccccccc'; }; _tc_acquire T1 --force >/dev/null 2>&1 )
  git -C "$d" commit -qam other
  run git -C "$d" -c merge.conflictstyle=merge merge forced
  [ "$status" -ne 0 ]
  [[ "$output" == *"CONFLICT"* ]]
}

@test "no skill script, skill doc or caller passes --force to task_claim.sh acquire (manual-only)" {
  # Only the script itself, its tests, and the docs that describe the flag may
  # mention it. Every other file that invokes task_claim.sh must not.
  run bash -c "cd '$REPO_ROOT' && grep -rIl -E 'task_claim\\.sh[^|;&]*(acquire|--force)|acquire[^|;&]*--force' \
    --include='*.sh' --include='*.md' --include='*.py' --include='*.yml' . \
    | grep -v -E '^\\./(_session/task_claim\\.sh|tests/|claim/SKILL\\.md|_session/README\\.md|lifecycle\\.md|dev/)' \
    | xargs -r grep -n -E -- '--force' | grep -E 'task_claim|acquire' || true"
  [ -z "$output" ]
}

@test "the drive, autopilot, address-pr and preflight scripts never mention --force on a claim" {
  for f in drive/scripts/preflight.sh address-pr/scripts/entry-gate.sh drive/SKILL.md autopilot/SKILL.md address-pr/SKILL.md; do
    [ -f "$REPO_ROOT/$f" ] || continue
    run bash -c "grep -n -E 'acquire.*--force|--force.*acquire|task_claim.*--force' '$REPO_ROOT/$f'"
    [ "$status" -eq 1 ]
  done
}

@test "a plain acquire then release leaves no claimed_takeover_from line behind" {
  _force_setup ""
  _tc_acquire T1 >/dev/null 2>&1
  _tc_release T1 >/dev/null
  ! grep -q claimed_takeover_from "$F"
  _tc_acquire T1 >/dev/null 2>&1
  _tc_release_others >/dev/null
  ! grep -q claimed_takeover_from "$F"
}

@test "acquire --force records a previous claimant containing backslashes verbatim" {
  _force_setup 'Al\ex\tb'
  _tc_acquire T1 --force >/dev/null 2>&1
  [ "$(_tc_fm_get "$F" claimed_takeover_from)" = 'Al\ex\tb' ]
}

@test "acquire rejects a flag in the task-id position (exit 64)" {
  _force_setup "cc1-22222222:bbbbbbbbbbbbbbbb"
  run _tc_acquire --force T1
  [ "$status" -eq 64 ]
  run _tc_acquire --force
  [ "$status" -eq 64 ]
  [ "$(_tc_fm_get "$F" claimed_by)" = "cc1-22222222:bbbbbbbbbbbbbbbb" ]
}

@test "the no-caller guard's pattern does flag a planted caller (positive control)" {
  d="$BATS_TEST_TMPDIR/ctl"; mkdir -p "$d"
  printf 'bash _session/task_claim.sh acquire T1 --force\n' > "$d/x.sh"
  run grep -E 'task_claim\.sh[^|;&]*(acquire|--force)|acquire[^|;&]*--force' "$d/x.sh"
  [ "$status" -eq 0 ]
}

# --- a claim stamped under the pre-6.2.1 identity still reads as mine (T20261109-274750) ---

_legacy_setup() {
  export CLAIMANT_LEGACY_STATE_DIR="$BATS_TEST_TMPDIR/legacy"
  mkdir -p "$CLAIMANT_LEGACY_STATE_DIR"
  printf 'deadbeef' > "$CLAIMANT_LEGACY_STATE_DIR/machine-id"
  printf 'legacysecretlegacysecretlegacyse' > "$CLAIMANT_LEGACY_STATE_DIR/claimant-secret"
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  F="$TASK_CLAIM_DIR/T1-a.md"
  OLD="$(claimant_legacy_id)"
  _tc_fm_set "$F" claimed_by "$OLD"; _tc_fm_set "$F" status "In Progress"
}

@test "_tc_decide: the clone's pre-6.2.1 id is mine, a stranger is still other" {
  _legacy_setup
  [ "$(_tc_decide "$OLD" "$(_tc_claimant_id)")" = "mine" ]
  [ "$(_tc_decide "cc1-9f320372:5c00aba90423c4bb" "$(_tc_claimant_id)")" = "other" ]
}

@test "acquire on a pre-6.2.1-stamped claim says mine and re-stamps to the current id" {
  _legacy_setup
  run _tc_acquire T1
  [ "$status" -eq 0 ]
  [[ "$output" == *"mine"* ]]
  [ "$(_tc_fm_get "$F" claimed_by)" = "$(_tc_claimant_id)" ]
}

@test "release-others frees a claim stamped under the pre-6.2.1 identity" {
  _legacy_setup
  run _tc_release_others
  [[ "$output" == *"released:T1"* ]]
  [ -z "$(_tc_fm_get "$F" claimed_by)" ]
}

@test "without a legacy pair behavior is unchanged: a foreign claim is still refused" {
  export CLAIMANT_LEGACY_STATE_DIR="$BATS_TEST_TMPDIR/none"
  TASK_CLAIM_DIR="$BATS_TEST_TMPDIR/dev/TODO"; mkdir -p "$TASK_CLAIM_DIR"
  _mk_task_file "$TASK_CLAIM_DIR/T1-a.md"
  _tc_fm_set "$TASK_CLAIM_DIR/T1-a.md" claimed_by "cc1-deadbeef:0123456789abcdef"
  run _tc_acquire T1
  [ "$status" -eq 3 ]
}

@test "_tc_decide: the legacy pair's id for a DIFFERENT clone path is still other" {
  _legacy_setup
  other_path_id="$(claimant_legacy_id /some/other/clone)"
  [ "$other_path_id" != "$OLD" ]
  [ "$(_tc_decide "$other_path_id" "$(_tc_claimant_id)")" = "other" ]
}

@test "reclaim sweep never frees a claim stamped under this clone's pre-6.2.1 identity" {
  source "$REPO_ROOT/_session/reclaim_sweep.sh"
  _legacy_setup
  G="$TASK_CLAIM_DIR/T20261109-000001-sweep.md"
  mv "$F" "$G"
  _tc_reclaimable() { printf 'reclaimable\n'; }
  # positive control: a foreign claim IS freed by the same sweep
  H="$TASK_CLAIM_DIR/T20261109-000002-foreign.md"
  cp "$G" "$H"; _tc_fm_set "$H" claimed_by "cc1-9f320372:5c00aba90423c4bb"
  run reclaim_sweep --apply
  [ "$(_tc_fm_get "$G" claimed_by)" = "$OLD" ]
  [ -z "$(_tc_fm_get "$H" claimed_by)" ]
}

# --- T20261207-165038: docs-only journal amendment on a closed task ----------

_amend_stubs() { # closed task in the journal; $1 = changed paths (newline-separated)
  session_pr_task_id()                 { printf 'T20261207-165038'; }
  _tc_resolve_task_location()          { return 1; }
  _tc_pr_has_cross_repo_task_link()    { return 1; }
  _tc_resolve_task_location_head()     { return 1; }
  AMEND_PATHS="$1"
  _session_gh() {
    case "$*" in
      "repo view"*) printf 'O/R' ;;
      "api /repos/O/R/contents/dev/JOURNAL"*) printf '2026-12-01-T20261207-165038-x.md\n2026-12-01-T1-y.md\n' ;;
      "pr view 834 --json files"*) printf '%s\n' "$AMEND_PATHS" ;;
      "pr view 834 --json changedFiles"*) printf '%s' "${AMEND_TOTAL:-$(printf '%s\n' "$AMEND_PATHS" | grep -c .)}" ;;
      *) return 1 ;;
    esac
  }
}

@test "pr-owner: docs-only journal amendment of a closed task -> untracked (PR 834 shape)" {
  _amend_stubs 'dev/JOURNAL/2026-12-01-T20261207-165038-x.md'
  [ "$(_tc_pr_owner 834)" = "untracked" ]
}

@test "pr-owner: code PR on a closed task -> still unknown" {
  _amend_stubs $'dev/JOURNAL/2026-12-01-T20261207-165038-x.md\n_session/task_claim.sh'
  [ "$(_tc_pr_owner 834)" = "unknown" ]
}

@test "pr-owner: journal-only PR but the task is not in the journal -> unknown" {
  _amend_stubs 'dev/JOURNAL/2026-12-01-T1-y.md'
  session_pr_task_id() { printf 'T20261207-999999'; }
  [ "$(_tc_pr_owner 834)" = "unknown" ]
}

@test "pr-owner: journal listing or file list fails -> unknown (fail closed)" {
  _amend_stubs 'dev/JOURNAL/2026-12-01-T20261207-165038-x.md'
  _session_gh() { case "$*" in "repo view"*) printf 'O/R' ;; *) return 1 ;; esac; }
  [ "$(_tc_pr_owner 834)" = "unknown" ]
}

@test "pr-owner: file list shorter than changedFiles (capped) -> unknown (fail closed)" {
  _amend_stubs 'dev/JOURNAL/2026-12-01-T20261207-165038-x.md'
  AMEND_TOTAL=150
  [ "$(_tc_pr_owner 834)" = "unknown" ]
}
