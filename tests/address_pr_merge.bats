#!/usr/bin/env bats
# address-pr/scripts/merge.sh — merge only behind a passing pre-merge-check.sh.

load test_helper

MERGE="$REPO_ROOT/address-pr/scripts/merge.sh"

setup() {
  export GATE_LOG="$BATS_TEST_TMPDIR/gate.log" GH_LOG="$BATS_TEST_TMPDIR/gh.log"
  : > "$GATE_LOG"; : > "$GH_LOG"
  printf '#!/usr/bin/env bash\necho "gate $*" >> "$GATE_LOG"\nexit "${GATE_RC:-0}"\n' > "$BATS_TEST_TMPDIR/gate.sh"
  printf '#!/usr/bin/env bash\necho "gh $*" >> "$GH_LOG"\nexit "${GH_RC:-0}"\n' > "$BATS_TEST_TMPDIR/gh.sh"
  printf '#!/usr/bin/env bash\necho "support $*" >> "$GATE_LOG"\nexit "${SUPPORT_RC:-0}"\n' > "$BATS_TEST_TMPDIR/support.sh"
  export SUPPORT_GATE_SH="$BATS_TEST_TMPDIR/support.sh"
  export PRE_MERGE_CHECK_SH="$BATS_TEST_TMPDIR/gate.sh" GH_SH="$BATS_TEST_TMPDIR/gh.sh"
}

@test "gate passes: merges with rebase and delete-branch" {
  run bash "$MERGE" 7
  [ "$status" -eq 0 ]
  grep -qx 'gh pr merge 7 --rebase --delete-branch' "$GH_LOG"
}

@test "gate passes with --auto: arms auto-merge" {
  run bash "$MERGE" 7 --auto
  [ "$status" -eq 0 ]
  grep -qx 'gh pr merge 7 --auto --rebase --delete-branch' "$GH_LOG"
}

@test "gate fails: exit 30 and gh pr merge is never called" {
  GATE_RC=1 run bash "$MERGE" 7
  [ "$status" -eq 30 ]
  [ ! -s "$GH_LOG" ]
  GATE_RC=1 run bash "$MERGE" 7 --auto
  [ "$status" -eq 30 ]
  [ ! -s "$GH_LOG" ]
}

@test "support gate fails: exit 30, no merge" {
  SUPPORT_RC=1 run bash "$MERGE" 7
  [ "$status" -eq 30 ]
  [ ! -s "$GH_LOG" ]
}

@test "gh merge failure propagates its exit code" {
  GH_RC=5 run bash "$MERGE" 7
  [ "$status" -eq 5 ]
}

@test "usage errors exit 2 without running the gate" {
  run bash "$MERGE"; [ "$status" -eq 2 ]
  run bash "$MERGE" abc; [ "$status" -eq 2 ]
  run bash "$MERGE" 7 --force; [ "$status" -eq 2 ]
  [ ! -s "$GATE_LOG" ]
}
