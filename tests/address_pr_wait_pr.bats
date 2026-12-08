#!/usr/bin/env bats
# address-pr/scripts/wait-pr.sh (outcome mapping) and rebase-pr.sh (DIRTY PR rebase).
# Deterministic and offline: a stub gh wrapper (GH_SH) serves canned PR JSON per poll, poll
# intervals are 0, WAIT_PR_NOW fixes the clock; rebase tests use throwaway local git repos.

load test_helper
bats_require_minimum_version 1.5.0

WAIT="$REPO_ROOT/address-pr/scripts/wait-pr.sh"
REBASE="$REPO_ROOT/address-pr/scripts/rebase-pr.sh"

setup() {
  export STUB_DIR="$BATS_TEST_TMPDIR/stub"; mkdir -p "$STUB_DIR"
  export STUB_LOG="$STUB_DIR/calls.log"; : > "$STUB_LOG"; echo 0 > "$STUB_DIR/polls"
  # Stub gh: serves $STUB_DIR/poll_N.json (the last one repeats); STUB_GH_RC=1 makes it fail.
  cat > "$STUB_DIR/gh.sh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_LOG"
[ "${STUB_GH_RC:-0}" = 0 ] || exit "$STUB_GH_RC"
n=$(( $(cat "$STUB_DIR/polls") + 1 )); echo "$n" > "$STUB_DIR/polls"
f="$STUB_DIR/poll_$n.json"; [ -f "$f" ] || f="$(ls "$STUB_DIR"/poll_*.json | sort -V | tail -1)"
cat "$f"
STUB
  export GH_SH="$STUB_DIR/gh.sh" WAIT_PR_INTERVAL=0 WAIT_PR_TRIES=3
}

# pr <poll-number> <state> <mergeStateStatus> <reviewDecision> <rollup-json>
pr() { printf '{"state":"%s","mergeStateStatus":"%s","reviewDecision":"%s","statusCheckRollup":%s}\n' "$2" "$3" "$4" "$5" > "$STUB_DIR/poll_$1.json"; }
OKS='[{"status":"COMPLETED","conclusion":"SUCCESS"},{"state":"SUCCESS"}]'
RUN='[{"status":"COMPLETED","conclusion":"SUCCESS"},{"status":"IN_PROGRESS","conclusion":null}]'
BAD='[{"status":"COMPLETED","conclusion":"SUCCESS"},{"status":"COMPLETED","conclusion":"FAILURE"}]'
wait_pr() { run --separate-stderr bash "$WAIT" "$@"; }

@test "wait-pr: MERGED -> merged, exit 0" {
  pr 1 MERGED UNKNOWN "" "$OKS"; wait_pr 7
  [ "$status" -eq 0 ]; [ "$output" = merged ]
}

@test "wait-pr: CLOSED -> closed, exit 12" {
  pr 1 CLOSED UNKNOWN "" "[]"; wait_pr 7
  [ "$status" -eq 12 ]; [ "$output" = closed ]
}

@test "wait-pr: green and CLEAN -> green-not-merged, exit 10" {
  pr 1 OPEN CLEAN "" "$OKS"; wait_pr 7
  [ "$status" -eq 10 ]; [ "$output" = green-not-merged ]
}

@test "wait-pr: no checks at all and CLEAN counts as green (docs-only PR)" {
  pr 1 OPEN CLEAN "" "[]"; wait_pr 7
  [ "$status" -eq 10 ]
}

@test "wait-pr: a failed check -> checks-failed, exit 13, without waiting out the budget" {
  pr 1 OPEN UNSTABLE "" "$BAD"; wait_pr 7
  [ "$status" -eq 13 ]; [ "$output" = checks-failed ]
  [ "$(cat "$STUB_DIR/polls")" -eq 1 ]
}

@test "wait-pr: cancelled, timed-out and StatusContext FAILURE all count as failed" {
  for r in '[{"status":"COMPLETED","conclusion":"CANCELLED"}]' '[{"status":"COMPLETED","conclusion":"TIMED_OUT"}]' '[{"state":"FAILURE"}]' '[{"state":"ERROR"}]'; do
    pr 1 OPEN UNSTABLE "" "$r"; echo 0 > "$STUB_DIR/polls"; wait_pr 7
    [ "$status" -eq 13 ]
  done
}

@test "wait-pr: DIRTY -> conflict, exit 14, even while checks are pending" {
  pr 1 OPEN DIRTY "" "$RUN"; wait_pr 7
  [ "$status" -eq 14 ]; [ "$output" = conflict ]
}

@test "wait-pr: BEHIND with green checks -> behind, exit 16" {
  pr 1 OPEN BEHIND "" "$OKS"; wait_pr 7
  [ "$status" -eq 16 ]; [ "$output" = behind ]
}

@test "wait-pr: green but BLOCKED or REVIEW_REQUIRED -> blocked-approval, exit 15" {
  pr 1 OPEN BLOCKED REVIEW_REQUIRED "$OKS"; wait_pr 7
  [ "$status" -eq 15 ]; [ "$output" = blocked-approval ]
  pr 1 OPEN CLEAN REVIEW_REQUIRED "$OKS"; echo 0 > "$STUB_DIR/polls"; wait_pr 7
  [ "$status" -eq 15 ]
}

@test "wait-pr: pending checks are polled until they turn green" {
  pr 1 OPEN UNSTABLE "" "$RUN"; pr 2 OPEN UNSTABLE "" "$RUN"; pr 3 OPEN CLEAN "" "$OKS"; wait_pr 7
  [ "$status" -eq 10 ]; [ "$(cat "$STUB_DIR/polls")" -eq 3 ]
}

@test "wait-pr: pending the whole window -> still-pending, exit 11 (call again)" {
  pr 1 OPEN UNSTABLE "" "$RUN"; wait_pr 7
  [ "$status" -eq 11 ]; [ "$output" = still-pending ]; [ "$(cat "$STUB_DIR/polls")" -eq 3 ]
}

@test "wait-pr: mergeStateStatus UNKNOWN is treated as pending, never as green" {
  pr 1 OPEN UNKNOWN "" "$OKS"; wait_pr 7
  [ "$status" -eq 11 ]
}

@test "wait-pr: pending past WAIT_PR_DEADLINE -> budget-exhausted, exit 17, on the first poll" {
  pr 1 OPEN UNSTABLE "" "$RUN"
  WAIT_PR_NOW=2000 WAIT_PR_DEADLINE=1000 wait_pr 7
  [ "$status" -eq 17 ]; [ "$output" = budget-exhausted ]; [ "$(cat "$STUB_DIR/polls")" -eq 1 ]
}

@test "wait-pr: an actionable outcome beats an expired deadline" {
  pr 1 OPEN CLEAN "" "$OKS"
  WAIT_PR_NOW=2000 WAIT_PR_DEADLINE=1000 wait_pr 7
  [ "$status" -eq 10 ]
}

@test "wait-pr: unreadable or garbage output is never green (exit 4)" {
  STUB_GH_RC=1 wait_pr 7; [ "$status" -eq 4 ]
  echo 'not json' > "$STUB_DIR/poll_1.json"; wait_pr 7; [ "$status" -eq 4 ]
}

@test "wait-pr: read-only, only 'pr view' is called" {
  pr 1 OPEN CLEAN "" "$OKS"; wait_pr 7
  ! grep -qv '^pr view 7 ' "$STUB_LOG"
}

@test "wait-pr: usage errors exit 2" {
  wait_pr; [ "$status" -eq 2 ]
  wait_pr abc; [ "$status" -eq 2 ]
  WAIT_PR_TRIES=0 wait_pr 7; [ "$status" -eq 2 ]
  WAIT_PR_DEADLINE=soon wait_pr 7; [ "$status" -eq 2 ]
}

# --- rebase-pr.sh (local git only) ---

mkrepo() {
  O="$BATS_TEST_TMPDIR/origin.git"; W="$BATS_TEST_TMPDIR/work"
  git init -q --bare -b main "$O"; git clone -q "$O" "$W" 2>/dev/null; cd "$W"
  git_identity "$W"
  mkdir -p dev/TODO; printf '# Queue\n\n- [T1](a.md): one\n' > dev/TODO/queue.md; echo base > f.txt
  git add -A; git commit -qm base; git push -q origin main
  git checkout -q -b pr
}
advance_main() { # advance_main <file> <content...>: commit on origin/main from a second clone
  local f="$1"; shift
  git clone -q "$O" "$BATS_TEST_TMPDIR/other" 2>/dev/null
  ( cd "$BATS_TEST_TMPDIR/other"; git_identity "$BATS_TEST_TMPDIR/other"
    printf '%s\n' "$@" >> "$f"; git add -A; git commit -qm adv; git push -q origin main )
  rm -rf "$BATS_TEST_TMPDIR/other"
}

@test "rebase-pr: already contains origin/main -> up-to-date" {
  mkrepo; run bash "$REBASE"; [ "$status" -eq 0 ]; [ "$output" = up-to-date ]
}

@test "rebase-pr: clean rebase when main moved without conflict" {
  mkrepo; echo mine > mine.txt; git add -A; git commit -qm mine
  advance_main other.txt hi
  run bash "$REBASE"; [ "$status" -eq 0 ]; [ "$output" = rebased ]
  git merge-base --is-ancestor origin/main HEAD
}

@test "rebase-pr: queue.md-only conflict is resolved mechanically, both entries kept, no duplicates" {
  mkrepo; echo '- [T2](b.md): two' >> dev/TODO/queue.md; git commit -qam q2
  advance_main dev/TODO/queue.md '- [T3](c.md): three'
  run bash "$REBASE"; [ "$status" -eq 0 ]; [ "$output" = rebased-queue ]
  grep -q '^- \[T2\]' dev/TODO/queue.md; grep -q '^- \[T3\]' dev/TODO/queue.md
  [ "$(grep -c '^- \[T1\]' dev/TODO/queue.md)" -eq 1 ]
  ! grep -q -e '^<<<<<<<' -e '^>>>>>>>' -e '^=======$' dev/TODO/queue.md
  git merge-base --is-ancestor origin/main HEAD; [ -z "$(git status --porcelain)" ]
}

@test "rebase-pr: a task the PR closed (removed from queue.md) stays closed after the 3-way resolution" {
  mkrepo; printf -- '- [T3](c.md): three\n' >> dev/TODO/queue.md; git commit -qam t3; git push -q origin pr:main
  git fetch -q origin; git reset -q --hard origin/main; git checkout -q -B pr
  sed -i.bak '/^- \[T3\]/d' dev/TODO/queue.md; rm -f dev/TODO/queue.md.bak; git commit -qam close3
  advance_main dev/TODO/queue.md '- [T4](d.md): four'
  run bash "$REBASE"; [ "$status" -eq 0 ]; [ "$output" = rebased-queue ]
  ! grep -q '^- \[T3\]' dev/TODO/queue.md; grep -q '^- \[T4\]' dev/TODO/queue.md; grep -q '^- \[T1\]' dev/TODO/queue.md
}

@test "rebase-pr: a setext underline outside the conflict survives the queue resolution" {
  mkrepo; printf 'Title\n=======\n' >> dev/TODO/queue.md; git commit -qam setext; git push -q origin pr:main
  git fetch -q origin; git reset -q --hard origin/main; git checkout -q -B pr
  echo '- [T2](b.md): two' >> dev/TODO/queue.md; git commit -qam q2
  advance_main dev/TODO/queue.md '- [T3](c.md): three'
  run bash "$REBASE"; [ "$status" -eq 0 ]; grep -q '^=======$' dev/TODO/queue.md
}

@test "rebase-pr: a conflict in any other file aborts with exit 20 and restores the branch" {
  mkrepo; echo mine >> f.txt; git commit -qam mine; before="$(git rev-parse HEAD)"
  advance_main f.txt theirs
  run bash "$REBASE"; [ "$status" -eq 20 ]; [[ "$output" == "conflict-other: f.txt" ]]
  [ "$(git rev-parse HEAD)" = "$before" ]; [ -z "$(git status --porcelain)" ]
}

@test "rebase-pr: mixed queue.md and other-file conflict is not resolved (exit 20)" {
  mkrepo; echo '- [T2](b.md): two' >> dev/TODO/queue.md; echo mine >> f.txt; git commit -qam both
  advance_main dev/TODO/queue.md '- [T3](c.md): three'; advance_main f.txt theirs
  run bash "$REBASE"; [ "$status" -eq 20 ]; [[ "$output" == *f.txt* ]]
}

@test "rebase-pr: refuses on the base branch and on a dirty tree (exit 3)" {
  mkrepo; git checkout -q main; run bash "$REBASE"; [ "$status" -eq 3 ]
  git checkout -q pr; echo x >> f.txt; run bash "$REBASE"; [ "$status" -eq 3 ]
}

@test "rebase-pr: usage error exits 2" {
  run bash "$REBASE" a b; [ "$status" -eq 2 ]
}
