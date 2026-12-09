#!/usr/bin/env bats
# Tests for _repos/resolve.sh (repo-resolve) and `repos.sh resolve|switch`
# (T20261031-139856, PR 2). Hermetic: temp registry via CLAUDE_CONFIG_DIR,
# real git repos. `switch` sets the active-repo pointer (T20261209-117117).

load test_helper

REPOS="$REPO_ROOT/_repos/repos.sh"

setup() {
  ROOT="$(cd "$BATS_TEST_TMPDIR" && pwd -P)/ws"
  mkdir -p "$ROOT"
  export CLAUDE_CONFIG_DIR="$BATS_TEST_TMPDIR/cfg"
  unset CCXP_REPO
  REG="$CLAUDE_CONFIG_DIR/ccxp-repos.json"
}

mkrepo() {
  local d="$1" marker="${2:-1}"
  mkdir -p "$d"
  git -C "$d" init -q .
  git_identity "$d"
  if [ "$marker" = 1 ]; then mkdir -p "$d/dev/TODO"; : >"$d/dev/TODO/.gitkeep"; fi
  : >"$d/README"
  git -C "$d" add -A
  git -C "$d" commit -q -m init
}

# fixture: four registered repos; synx-skills has slug + alias.
fixture() {
  mkrepo "$ROOT/synx-skills"
  mkrepo "$ROOT/synx-data-labs"
  mkrepo "$ROOT/other"
  mkrepo "$ROOT/ccxp-skills"
  git -C "$ROOT/synx-skills" remote add origin git@host:Org/synx-skills.git
  bash "$REPOS" scan "$ROOT" >/dev/null
  jq '(.repos[] | select(.name == "synx-skills")).aliases = ["sk"]' "$REG" >"$REG.new" && mv "$REG.new" "$REG"
}

@test "tier exact/prefix/substring/subsequence" {
  fixture
  run bash "$REPOS" resolve synx-skills
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-skills" ]
  run bash "$REPOS" resolve SYNX-SKILLS
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-skills" ]
  run bash "$REPOS" resolve sk
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-skills" ]
  run bash "$REPOS" resolve synx-d
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-data-labs" ]
  run bash "$REPOS" resolve labs
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-data-labs" ]
  run bash "$REPOS" resolve sdl
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-data-labs" ]
}

@test "ambiguous prefix exits 3 with candidates and never widens" {
  fixture
  run bash "$REPOS" resolve synx
  [ "$status" -eq 3 ]
  [ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 2 ]
  # sorted by name: synx-data-labs before synx-skills; tab separated path, name, slug
  [ "$(printf '%s\n' "$output" | sed -n 1p | cut -f2)" = "synx-data-labs" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p | cut -f1)" = "$ROOT/synx-skills" ]
  [ "$(printf '%s\n' "$output" | sed -n 2p | cut -f3)" = "Org/synx-skills" ]
}

@test "same folder name under two orgs is ambiguous" {
  mkrepo "$ROOT/a/dup"
  mkrepo "$ROOT/b/dup"
  bash "$REPOS" scan "$ROOT" >/dev/null
  run bash "$REPOS" resolve dup
  [ "$status" -eq 3 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p | cut -f1)" = "$ROOT/a/dup" ]
}

@test "no match exits 4 and points at /repo scan" {
  fixture
  run bash "$REPOS" resolve zzzz
  [ "$status" -eq 4 ]
  [[ "$output" == *"/repo scan"* ]]
}

@test "owner/name is a name, not a path" {
  fixture
  cd "$BATS_TEST_TMPDIR"
  run bash "$REPOS" resolve org/synx-skills
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-skills" ]
}

@test "bare name never read as a folder" {
  fixture
  mkdir -p "$BATS_TEST_TMPDIR/cwd/other"
  cd "$BATS_TEST_TMPDIR/cwd"
  run bash "$REPOS" resolve other
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/other" ]
}

@test "stale registry path is ignored, not resolved" {
  fixture
  mkdir -p "$BATS_TEST_TMPDIR/graveyard"
  mv "$ROOT/other" "$BATS_TEST_TMPDIR/graveyard/other"
  run bash "$REPOS" resolve other
  [ "$status" -eq 4 ]
}

@test "malformed registry exits 6" {
  mkdir -p "$CLAUDE_CONFIG_DIR"
  printf '{broken' >"$REG"
  run bash "$REPOS" resolve anything
  [ "$status" -eq 6 ]
}

@test "--repo then CCXP_REPO then PWD order" {
  fixture
  cd "$ROOT/synx-skills"
  run bash "$REPOS" resolve
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-skills" ]
  CCXP_REPO=other run bash "$REPOS" resolve
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/other" ]
  CCXP_REPO=other run bash "$REPOS" resolve sdl
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/synx-data-labs" ]
}

@test "resolve outside a git repo exits 2" {
  mkdir -p "$BATS_TEST_TMPDIR/nogit"
  cd "$BATS_TEST_TMPDIR/nogit"
  run env GIT_CEILING_DIRECTORIES="$BATS_TEST_TMPDIR" bash "$REPOS" resolve
  [ "$status" -eq 2 ]
}

@test "PWD fallback needs dev/TODO unless --any" {
  mkrepo "$ROOT/plain" 0
  cd "$ROOT/plain"
  run bash "$REPOS" resolve
  [ "$status" -eq 5 ]
  run bash "$REPOS" resolve --any
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/plain" ]
}

@test "unregistered path refused, --any accepts" {
  fixture
  mkrepo "$BATS_TEST_TMPDIR/stranger"
  run bash "$REPOS" resolve "$BATS_TEST_TMPDIR/stranger"
  [ "$status" -eq 5 ]
  run bash "$REPOS" resolve "$BATS_TEST_TMPDIR/stranger" --any
  [ "$status" -eq 0 ]; [ "$output" = "$(cd "$BATS_TEST_TMPDIR/stranger" && pwd -P)" ]
}

@test "registered path and subfolder resolve to the toplevel" {
  fixture
  mkdir -p "$ROOT/other/sub/deeper"
  run bash "$REPOS" resolve "$ROOT/other/sub/deeper"
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/other" ]
  cd "$ROOT"
  run bash "$REPOS" resolve ./other
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/other" ]
}

@test "worktree path accepted via git worktree list" {
  fixture
  git -C "$ROOT/other" worktree add -q "$ROOT/other-wt" -b wtb
  run bash "$REPOS" resolve "$ROOT/other-wt"
  [ "$status" -eq 0 ]; [ "$output" = "$ROOT/other-wt" ]
}

@test "usage: unknown argument to repo-resolve exits 2" {
  run bash -c "source '$REPOS'; repo-resolve --bogus"
  [ "$status" -eq 2 ]
}

@test "sourcing resolve.sh has no side effects and never changes directory" {
  fixture
  run bash -c "cd '$ROOT/other' && source '$REPOS' && repo-resolve --repo sdl >/dev/null && pwd -P"
  [ "$status" -eq 0 ]
  [ "$output" = "$ROOT/other" ]
}

@test "switch sets the active pointer and prints it on its own first line" {
  fixture
  run bash "$REPOS" switch sdl
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "Active repo: $ROOT/synx-data-labs" ]
  [[ "$output" == *"working directory did not change"* ]]
  [[ "$output" != *"/cd "* ]]
  [ "$(cat "$CLAUDE_CONFIG_DIR/state/ccxp-active-repo")" = "$ROOT/synx-data-labs" ]
  [ "$(ls -l "$CLAUDE_CONFIG_DIR/state/ccxp-active-repo" | cut -c1-10)" = "-rw-------" ]
}

@test "switch ambiguity lists candidates with exit 3" {
  fixture
  run bash "$REPOS" switch synx
  [ "$status" -eq 3 ]
  [[ "$output" == *"$ROOT/synx-data-labs"* ]]
  [[ "$output" == *"$ROOT/synx-skills"* ]]
}

@test "switch with no match exits 4 and writes nothing; a switch never runs cd or checkout" {
  fixture
  run bash "$REPOS" switch zzzz
  [ "$status" -eq 4 ]
  [ ! -e "$CLAUDE_CONFIG_DIR/state/ccxp-active-repo" ]
  cd "$ROOT/other"
  before="$(git rev-parse HEAD)"
  branch="$(git symbolic-ref --short HEAD)"
  bash "$REPOS" switch sdl >/dev/null
  [ "$(pwd -P)" = "$ROOT/other" ]
  [ "$(git rev-parse HEAD)" = "$before" ]
  [ "$(git symbolic-ref --short HEAD)" = "$branch" ]
}

@test "switch says already here for the current repo" {
  fixture
  cd "$ROOT/other"
  run bash "$REPOS" switch other
  [ "$status" -eq 0 ]
  [[ "$output" == "Already in $ROOT/other;"* ]]
  [ ! -e "$CLAUDE_CONFIG_DIR/state/ccxp-active-repo" ]
}

@test "path with spaces is stored verbatim" {
  mkrepo "$ROOT/with space/my repo"
  bash "$REPOS" scan "$ROOT" >/dev/null
  run bash "$REPOS" switch "my repo"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "Active repo: $ROOT/with space/my repo" ]
  [ "$(cat "$CLAUDE_CONFIG_DIR/state/ccxp-active-repo")" = "$ROOT/with space/my repo" ]
}

@test "repo.sh forwards switch and active" {
  fixture
  run bash "$REPO_ROOT/repo/scripts/repo.sh" switch sdl
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | sed -n 1p)" = "Active repo: $ROOT/synx-data-labs" ]
  run bash "$REPO_ROOT/repo/scripts/repo.sh" active
  [ "$output" = "Active repo: $ROOT/synx-data-labs" ]
}

@test "~user style values are paths, not names" {
  fixture
  run bash "$REPOS" resolve "~nosuchuser/x"
  [ "$status" -eq 4 ]
  [[ "$output" == *"not a folder"* ]]
}

@test "registry with a non-array repos field exits 6" {
  mkdir -p "$CLAUDE_CONFIG_DIR"
  printf '{"repos": "oops"}' >"$REG"
  run bash "$REPOS" resolve anything
  [ "$status" -eq 6 ]
  run bash "$REPOS" list
  [ "$status" -eq 6 ]
}
