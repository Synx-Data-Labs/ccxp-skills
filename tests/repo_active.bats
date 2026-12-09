#!/usr/bin/env bats
# Tests for the active-repo pointer (T20261209-117117): _repos/active.sh, the
# `repos.sh switch|active` verbs, and the read-only consumers that follow it
# (queue-op dry runs, todo-list, todo-next, HUD queue cell). Hermetic: temp
# profile dir, real git repos, no network.

load test_helper

REPOS="$REPO_ROOT/_repos/repos.sh"
ACTIVE="$REPO_ROOT/_repos/active.sh"

mkrepo() {
  local d="$1"
  mkdir -p "$d/dev/TODO"
  git -C "$d" init -q .
  git_identity "$d"
  printf -- '---\nstatus: Open\nestimation: 1\n---\n\n# %s: %s\n' "$2" "$3" >"$d/dev/TODO/$2-$4.md"
  printf '# Queue\n\n- [%s](%s-%s.md): %s\n' "$2" "$2" "$4" "$3" >"$d/dev/TODO/queue.md"
  git -C "$d" add -A
  git -C "$d" commit -q -m init
}

setup() {
  ROOT="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/ws"
  mkdir -p "$ROOT"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
  unset CCXP_REPO CCXP_PROFILE_DIR TODO_QUEUE_DIR CCXP_ACTIVE_REPO_FILE
  PTR="$CLAUDE_CONFIG_DIR/state/ccxp-active-repo"
  mkrepo "$ROOT/here" T20260101-000001 "Task here" here
  mkrepo "$ROOT/there" T20260101-000002 "Task there" there
  bash "$REPOS" scan "$ROOT" >/dev/null
}

@test "bare active reports none, then the pointer after a switch" {
  cd "$ROOT/here"
  run bash "$REPOS" active
  [[ "$output" == "Active repo: none (lookups use the current repo $ROOT/here)" ]]
  bash "$REPOS" switch there >/dev/null
  run bash "$REPOS" active
  [ "$output" = "Active repo: $ROOT/there" ]
}

@test "switch with no target and --clear both reset the pointer" {
  cd "$ROOT/here"
  bash "$REPOS" switch there >/dev/null
  [ -f "$PTR" ]
  run bash "$REPOS" switch
  [ "$status" -eq 0 ]
  [[ "$output" == "Active repo cleared"* ]]
  [ ! -e "$PTR" ]
  bash "$REPOS" switch there >/dev/null
  run bash "$REPOS" switch --clear
  [ "$status" -eq 0 ]
  [ ! -e "$PTR" ]
}

@test "switch never moves cwd, HEAD or branch of either repo" {
  cd "$ROOT/here"
  h1="$(git -C "$ROOT/here" rev-parse HEAD)"; h2="$(git -C "$ROOT/there" rev-parse HEAD)"
  b2="$(git -C "$ROOT/there" symbolic-ref --short HEAD)"
  bash "$REPOS" switch there >/dev/null
  [ "$(pwd -P)" = "$ROOT/here" ]
  [ "$(git -C "$ROOT/here" rev-parse HEAD)" = "$h1" ]
  [ "$(git -C "$ROOT/there" rev-parse HEAD)" = "$h2" ]
  [ "$(git -C "$ROOT/there" symbolic-ref --short HEAD)" = "$b2" ]
  [ -z "$(git -C "$ROOT/there" status --porcelain)" ]
}

@test "bare list ends with the active pointer" {
  cd "$ROOT/here"
  run bash "$REPOS" list
  [[ "$output" != *"Active repo:"* ]]
  bash "$REPOS" switch there >/dev/null
  run bash "$REPOS" list
  [ "$(printf '%s\n' "$output" | tail -n1)" = "Active repo: $ROOT/there" ]
}

@test "a stale pointer is ignored with a note, readers fall back to cwd" {
  cd "$ROOT/here"
  mkdir -p "$(dirname "$PTR")"; printf '%s\n' "$ROOT/gone" >"$PTR"
  run bash "$ACTIVE" get
  [ "$status" -eq 3 ]
  [ -z "$(bash "$ACTIVE" get 2>/dev/null || true)" ]
  run bash -c "source '$ACTIVE'; active-queue-dir"
  [ "$output" = "." ]
}

@test "set refuses a folder that is not a repo with dev/TODO" {
  mkdir -p "$ROOT/plain"
  run bash "$ACTIVE" set "$ROOT/plain"
  [ "$status" -eq 5 ]
  [ ! -e "$PTR" ]
}

@test "todo-list and todo-next read the pointed-at backlog" {
  cd "$ROOT/here"
  run bash "$REPO_ROOT/todo/scripts/todo-list.sh"
  [[ "$output" == *"T20260101-000001"* ]] && [[ "$output" != *"T20260101-000002"* ]]
  bash "$REPOS" switch there >/dev/null
  run bash "$REPO_ROOT/todo/scripts/todo-list.sh"
  [[ "$output" == *"T20260101-000002"* ]] && [[ "$output" != *"T20260101-000001"* ]]
  run bash "$REPO_ROOT/todo/scripts/todo-next.sh"
  [[ "$output" == *"T20260101-000002"* ]]
}

@test "an explicit TODO_QUEUE_DIR beats the pointer" {
  cd "$ROOT/here"
  bash "$REPOS" switch there >/dev/null
  TODO_QUEUE_DIR="$ROOT/here" run bash "$REPO_ROOT/todo/scripts/todo-list.sh"
  [[ "$output" == *"T20260101-000001"* ]]
}

@test "todo-next automation flags (drive/autopilot) ignore the pointer" {
  cd "$ROOT/here"
  bash "$REPOS" switch there >/dev/null
  run bash "$REPO_ROOT/todo/scripts/todo-next.sh" --skip-gated
  [[ "$output" == *"T20260101-000001"* ]]
  run bash "$REPO_ROOT/todo/scripts/todo-next.sh" --ids
  [[ "$output" == T20260101-000001* ]]
}

@test "queue-op dry run reads the pointed-at repo; a real run always acts on the cwd repo" {
  cd "$ROOT/here"
  bash "$REPOS" switch there >/dev/null
  run bash "$REPO_ROOT/stage/scripts/stage.sh" --dry-run T20260101-000002
  [ "$status" -eq 3 ]
  # a real run does not see the pointed-at repo's task, and writes nothing there
  run bash "$REPO_ROOT/stage/scripts/stage.sh" T20260101-000002
  [ "$status" -eq 1 ]
  [ -z "$(git -C "$ROOT/there" status --porcelain)" ]
  # a task created in the cwd repo is staged in the cwd repo despite the pointer
  printf -- '---\nstatus: Open\nestimation: 1\n---\n\n# T20260101-000005: Fresh\n' >dev/TODO/T20260101-000005-fresh.md
  run bash "$REPO_ROOT/stage/scripts/stage.sh" T20260101-000005
  [ "$status" -eq 0 ]
  grep -q T20260101-000005 "$ROOT/here/dev/TODO/queue.md"
  ! grep -q T20260101-000005 "$ROOT/there/dev/TODO/queue.md"
}

@test "queue-op with an explicit --repo writes there even with a pointer set" {
  cd "$ROOT/here"
  printf -- '---\nstatus: Open\nestimation: 1\n---\n\n# T20260101-000003: New\n' >dev/TODO/T20260101-000003-new.md
  run bash "$REPO_ROOT/stage/scripts/stage.sh" T20260101-000003
  [ "$status" -eq 0 ]
  bash "$REPOS" switch there >/dev/null
  printf -- '---\nstatus: Open\nestimation: 1\n---\n\n# T20260101-000004: Newer\n' >dev/TODO/T20260101-000004-newer.md
  run bash "$REPO_ROOT/stage/scripts/stage.sh" --repo "$ROOT/here" T20260101-000004
  [ "$status" -eq 0 ]
}

@test "HUD queue cell follows the pointer and tags active_repo" {
  command -v jq >/dev/null || skip "jq"
  cd "$ROOT/here"
  out="$(printf '{"cwd":"%s","queue_source":"working-tree"}' "$ROOT/here" | bash "$REPO_ROOT/hud/scripts/hud-data.sh")"
  [ "$(printf '%s' "$out" | jq -r '.queue.total')" = "1" ]
  [ "$(printf '%s' "$out" | jq -r '.queue.active_repo // "none"')" = "none" ]
  bash "$REPOS" switch there >/dev/null
  printf -- '---\nstatus: Open\nestimation: 1\n---\n\n# T20260101-000009: Extra\n' >"$ROOT/there/dev/TODO/T20260101-000009-extra.md"
  printf -- '- [T20260101-000009](T20260101-000009-extra.md): Extra\n' >>"$ROOT/there/dev/TODO/queue.md"
  out="$(printf '{"cwd":"%s","queue_source":"working-tree"}' "$ROOT/here" | bash "$REPO_ROOT/hud/scripts/hud-data.sh")"
  [ "$(printf '%s' "$out" | jq -r '.queue.total')" = "2" ]
  [ "$(printf '%s' "$out" | jq -r '.queue.active_repo')" = "there" ]
}

@test "dispatcher and skill docs name the pointer and never tell the user to cd" {
  grep -q 'repos.sh active' "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'Active repo' "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'ccxp-active-repo' "$REPO_ROOT/repo/SKILL.md"
  ! grep -q 'print the `/cd` line' "$REPO_ROOT/repo/SKILL.md"
}
