#!/usr/bin/env bats
# Tests for agent-pairing/scripts/repo-profile.sh: same / other / unknown for a repo's Claude profile.

load test_helper
RP="$REPO_ROOT/agent-pairing/scripts/repo-profile.sh"

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.claude" "$HOME/.claude-work" "$BATS_TEST_TMPDIR/org/repo"
  export CLAUDE_CONFIG_DIR="$HOME/.claude-work"
  # keep direnv out of the unit tests
  export PATH="$BATS_TEST_TMPDIR/nobin:$PATH"
  mkdir -p "$BATS_TEST_TMPDIR/nobin"; printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/nobin/direnv"; chmod +x "$BATS_TEST_TMPDIR/nobin/direnv"
  REPO="$BATS_TEST_TMPDIR/org/repo"
}

@test "same: .envrc sets CLAUDE_CONFIG_DIR to this session's profile" {
  echo 'export CLAUDE_CONFIG_DIR=$HOME/.claude-work' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$status" -eq 0 ]; [ "$output" = "same $HOME/.claude-work" ]
}

@test "other: .envrc points at the other profile" {
  echo 'export CLAUDE_CONFIG_DIR="$HOME/.claude"' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$status" -eq 0 ]; [ "$output" = "other $HOME/.claude" ]
}

@test "inherits through a parent .envrc (source_up style repo)" {
  echo 'CLAUDE_CONFIG_DIR=~/.claude/' > "$BATS_TEST_TMPDIR/org/.envrc"
  echo 'source_up' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$output" = "other $HOME/.claude" ]
}

@test "unknown: no .envrc anywhere, and no direnv answer" {
  run bash "$RP" "$REPO"
  [ "$status" -eq 0 ]; [ "$output" = "unknown -" ]
}

@test "the nearest .envrc wins over a parent" {
  echo 'export CLAUDE_CONFIG_DIR=$HOME/.claude' > "$BATS_TEST_TMPDIR/org/.envrc"
  echo 'export CLAUDE_CONFIG_DIR=$HOME/.claude-work' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$output" = "same $HOME/.claude-work" ]
}

@test "session without CLAUDE_CONFIG_DIR is ~/.claude" {
  unset CLAUDE_CONFIG_DIR
  echo 'export CLAUDE_CONFIG_DIR=$HOME/.claude' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$output" = "same $HOME/.claude" ]
}

@test "usage error on a missing path" {
  run bash "$RP" "$BATS_TEST_TMPDIR/nope"
  [ "$status" -eq 2 ]
}

@test "trailing comment, whitespace and CRLF are trimmed" {
  printf 'export CLAUDE_CONFIG_DIR=$HOME/.claude-work   # note\r\n' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$output" = "same $HOME/.claude-work" ]
}

@test "a value that cannot be resolved statically is unknown, never other" {
  echo 'export CLAUDE_CONFIG_DIR=$PWD/.c' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$output" = "unknown -" ]
}

@test "a parent .envrc counts only through source_up" {
  echo 'export CLAUDE_CONFIG_DIR=$HOME/.claude' > "$BATS_TEST_TMPDIR/org/.envrc"
  echo 'export FOO=1' > "$REPO/.envrc"
  run bash "$RP" "$REPO"
  [ "$output" = "unknown -" ]
}
