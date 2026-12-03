#!/usr/bin/env bats
# Tests for hud/scripts/hud-data.sh (the ccxp-hud mod's JSON data helper,
# T20261022-345549). Fixture repos only; never the developer's real state.

load test_helper
HUD="$REPO_ROOT/hud/scripts/hud-data.sh"
SCRIPT="$REPO_ROOT/hud/scripts/hud-lib.sh"

setup() {
  export HUD_BEHIND_STATE_DIR="$BATS_TEST_TMPDIR/hud-behind" # the behind fetch never touches ~/.claude
  export HUD_QUEUE_STATE_DIR="$BATS_TEST_TMPDIR/hud-queue" HUD_HWM_SYNC=1 HUD_NIGHTLY_OFF=1 HUD_TREND_OFF=1 # fetch stamps and the queue watermark never touch ~/.claude
  isolate_claimant_state
  export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/ledger.json"
  export LAST_INPUT_STATE_DIR="$BATS_TEST_TMPDIR/last-input"
  # Version segment: no real network, no writes under the developer's home.
  export HUD_VERSION_STATE_DIR="$BATS_TEST_TMPDIR/hud-version"
  export HUD_VERSION_REMOTE="$BATS_TEST_TMPDIR/no-such-remote"
  # Repo-identity fields: never read the developer's real gh config, direnv or cache.
  export CCXP_HUD_CACHE_DIR="$BATS_TEST_TMPDIR/hud-cache"
  export CCXP_HUD_CACHE_TTL=60
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/no-xdg"
  unset GH_CONFIG_DIR
  mkdir -p "$BATS_TEST_TMPDIR/fakebin"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$BATS_TEST_TMPDIR/fakebin/direnv"
  chmod +x "$BATS_TEST_TMPDIR/fakebin/direnv"
  export PATH="$BATS_TEST_TMPDIR/fakebin:$PATH"
}

# Resolve symlinks (macOS /var -> /private/var) the way the helper does, via
# git's toplevel, or the id would not match the helper's.
_clone_id() { bash -c "source '$SCRIPT'; sl-clone-id \"\$(git -C '$1' rev-parse --show-toplevel)\""; }

_make_repo() {
  local dir="$BATS_TEST_TMPDIR/$1"
  mkdir -p "$dir/dev/TODO"
  git -C "$dir" init -q -b main
  printf '%s' "$dir"
}

# $1 repo, $2 json state body (written verbatim)
_state() { printf '%s' "$2" > "$1/dev/.autopilot-state.json"; }

_iso_ago() { date -u -v-"$1"M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 minutes ago" +%Y-%m-%dT%H:%M:%SZ; }
_iso_ahead() { date -u -v+"$1"M +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "$1 minutes" +%Y-%m-%dT%H:%M:%SZ; }

_hud() { # $1 repo, rest = helper args
  local repo="$1"; shift
  printf '{"cwd":"%s","session_id":"sess1"%s}' "$repo" "${HUD_STDIN_EXTRA:-}" | bash "$HUD" "$@"
}

@test "hud-data.sh is executable and sourceable without running main" {
  [ -x "$HUD" ]
  run bash -c "source '$HUD'; type hud-data >/dev/null && echo OK"
  [ "$status" -eq 0 ]
  [[ "$output" == *OK* ]]
}

@test "--json: no task, no autopilot, branch from the repo" {
  local repo; repo=$(_make_repo r-plain)
  run _hud "$repo" --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .task_id <<<"$output")" = "" ]
  [ "$(jq -r .branch <<<"$output")" = "main" ]
  [ "$(jq -r .autopilot <<<"$output")" = "null" ]
}

@test "--json: claimed task id and title, never the claimed_by value" {
  local repo cid; repo=$(_make_repo r-claimed); cid=$(_clone_id "$repo")
  cat > "$repo/dev/TODO/T20260427-242654-x.md" <<EOT
---
claimed_by: ${cid}
---
# T20260427-242654: Fix the thing
EOT
  run _hud "$repo" --json
  [ "$(jq -r .task_id <<<"$output")" = "T20260427-242654" ]
  [ "$(jq -r .task_title <<<"$output")" = "Fix the thing" ]
  [[ "$output" != *"$cid"* ]]
}

@test "--json: a task claimed by another clone is not shown" {
  local repo; repo=$(_make_repo r-other)
  printf -- '---\nclaimed_by: otherhost:/other\n---\n# T20260427-242654: Not mine\n' > "$repo/dev/TODO/T20260427-242654-x.md"
  run _hud "$repo" --json
  [ "$(jq -r .task_id <<<"$output")" = "" ]
}

@test "--json: autopilot on and working" {
  local repo; repo=$(_make_repo r-run)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 90)\",\"stuck_count\":3,\"cycle_count\":10,\"last_outcome\":\"progress\",\"last_task\":\"T1-2\"}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.status <<<"$output")" = "on" ]
  [ "$(jq -r .autopilot.prefix <<<"$output")" = "[r]" ]
  [ "$(jq -r .autopilot.elapsed_hr <<<"$output")" = "2" ]
  [ "$(jq -r .autopilot.requested_hr <<<"$output")" = "0" ]
  [ "$(jq -r .autopilot.stuck <<<"$output")" = "3" ]
  [ "$(jq -r .autopilot.cycle <<<"$output")" = "10" ]
  [ "$(jq -r .autopilot.last_task <<<"$output")" = "T1-2" ]
}

@test "--json: autopilot.next_wake_at is epoch seconds, 0 when absent" {
  local repo; repo=$(_make_repo r-wake)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 90)\",\"stuck_count\":0,\"cycle_count\":1,\"next_wake_at\":\"2026-10-28T12:12:00Z\"}"
  run _hud "$repo" --json
  [ "$(jq -r '.autopilot.next_wake_at | . > 1700000000' <<<"$output")" = "true" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 90)\",\"stuck_count\":0,\"cycle_count\":1}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.next_wake_at <<<"$output")" = "0" ]
}

@test "--json: autopilot.busy_slots counts the parallel cycles (0 when none, 1 for a legacy busy mark)" {
  local repo; repo=$(_make_repo r-slots)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1,\"slots\":{\"1\":{\"task\":null,\"since\":\"$(_iso_ago 5)\"},\"2\":{\"task\":null,\"since\":\"$(_iso_ago 6)\"}}}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy_slots <<<"$output")" = "2" ]
  [ "$(jq -r .autopilot.busy <<<"$output")" = "true" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1,\"busy_since\":\"$(_iso_ago 5)\"}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy_slots <<<"$output")" = "1" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy_slots <<<"$output")" = "0" ]
}

@test "--json: autopilot.busy and current_task follow the state file" {
  local repo; repo=$(_make_repo r-busy)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1,\"busy_since\":\"$(_iso_ago 5)\",\"current_task\":\"T20261028-151063\"}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy <<<"$output")" = "true" ]
  [ "$(jq -r .autopilot.current_task <<<"$output")" = "T20261028-151063" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1,\"busy_since\":\"$(_iso_ago 5)\"}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy <<<"$output")" = "true" ]
  [ "$(jq -r .autopilot.current_task <<<"$output")" = "" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1,\"busy_since\":null,\"current_task\":null}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy <<<"$output")" = "false" ]
  [ "$(jq -r .autopilot.current_task <<<"$output")" = "" ]
}

@test "--json: autopilot backing off is [b]" {
  local repo; repo=$(_make_repo r-backoff)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 30)\",\"stuck_count\":2,\"cycle_count\":4,\"last_outcome\":\"stuck\",\"last_stuck_reason\":\"ci red\"}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.prefix <<<"$output")" = "[b]" ]
  [ "$(jq -r .autopilot.last_outcome <<<"$output")" = "stuck" ]
  [ "$(jq -r .autopilot.stuck_reason <<<"$output")" = "ci red" ]
}

@test "--json: autopilot idle is [i], still on" {
  local repo; repo=$(_make_repo r-idle)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 30)\",\"stuck_count\":0,\"cycle_count\":4,\"last_outcome\":\"idle\"}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.status <<<"$output")" = "on" ]
  [ "$(jq -r .autopilot.prefix <<<"$output")" = "[i]" ]
}

@test "--json: autopilot off (or an old-format file) is null" {
  local repo; repo=$(_make_repo r-off)
  _state "$repo" '{"schema":2,"status":"off","started_at":"2026-01-01T00:00:00Z","stuck_count":1,"cycle_count":3}'
  run _hud "$repo" --json
  [ "$(jq -r .autopilot <<<"$output")" = "null" ]
  _state "$repo" "{\"status\":\"running\",\"started_at\":\"$(_iso_ago 30)\",\"end_time\":\"$(_iso_ahead 270)\",\"stuck_count\":0,\"cycle_count\":4}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot <<<"$output")" = "null" ]
}

@test "--json: autopilot paused is [p], frozen at paused_at" {
  local repo; repo=$(_make_repo r-pause)
  _state "$repo" '{"schema":2,"status":"paused","started_at":"2026-01-01T00:00:00Z","paused_at":"2026-01-01T01:00:00Z","stuck_count":0,"cycle_count":2}'
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.status <<<"$output")" = "paused" ]
  [ "$(jq -r .autopilot.prefix <<<"$output")" = "[p]" ]
  [ "$(jq -r .autopilot.elapsed_hr <<<"$output")" = "1" ]
}

@test "--json: missing, malformed or garbage state gives autopilot null, exit 0" {
  local repo; repo=$(_make_repo r-bad)
  _state "$repo" '{not json'
  run _hud "$repo" --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .autopilot <<<"$output")" = "null" ]
  _state "$repo" '{"schema":2,"status":"on","started_at":"not-a-date","stuck_count":1,"cycle_count":1}'
  run _hud "$repo" --json
  [ "$(jq -r .autopilot <<<"$output")" = "null" ]
}

@test "--json: detached HEAD gives an empty branch" {
  local repo; repo=$(_make_repo r-detached)
  git_identity "$repo"
  git -C "$repo" commit -q --allow-empty -m init
  git -C "$repo" checkout -q --detach
  run _hud "$repo" --json
  [ "$(jq -r .branch <<<"$output")" = "" ]
}

@test "--json: a git worktree reports its own branch" {
  local repo; repo=$(_make_repo r-wt)
  git_identity "$repo"
  git -C "$repo" commit -q --allow-empty -m init
  git -C "$repo" worktree add -q -b wt-branch "$BATS_TEST_TMPDIR/wt"
  run _hud "$BATS_TEST_TMPDIR/wt" --json
  [ "$(jq -r .branch <<<"$output")" = "wt-branch" ]
  [ "$(jq -r .worktree <<<"$output")" = "wt" ]
}

@test "--json: the main checkout has an empty worktree name" {
  local repo; repo=$(_make_repo r-main-wt)
  run _hud "$repo" --json
  [ "$(jq -r .worktree <<<"$output")" = "" ]
}

@test "--json: has no last_input text key, and --with-last-input is ignored" {
  local repo; repo=$(_make_repo r-last)
  mkdir -p "$LAST_INPUT_STATE_DIR"
  printf 'hello there' > "$LAST_INPUT_STATE_DIR/sess1"
  run _hud "$repo" --json --with-last-input
  [ "$(jq -r 'has("last_input")' <<<"$output")" = "false" ]
  [[ "$output" != *"hello there"* ]]
}

@test "unparseable stdin or a non-repo cwd still prints valid JSON and exits 0" {
  run bash -c "echo garbage | bash '$HUD' --json"
  [ "$status" -eq 0 ]
  jq -e . <<<"$output" >/dev/null
  run bash -c "echo '{\"cwd\":\"/nonexistent/dir\"}' | bash '$HUD' --json"
  [ "$status" -eq 0 ]
  jq -e . <<<"$output" >/dev/null
}

@test "the helper makes no direct network call or home write (CI goes through hud-ci.sh, see hud_ci.bats)" {
  ! grep -nE 'curl|wget|https?://|> *"?\$HOME|~/\.claude' "$HUD"
}

@test "--json: merged_count is surfaced, a missing one is 0, ledger is null without a file" {
  local repo; repo=$(_make_repo r-merged)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 30)\",\"stuck_count\":0,\"cycle_count\":4,\"merged_count\":3}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.merged <<<"$output")" = "3" ]
  [ "$(jq -r .ledger <<<"$output")" = "null" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 30)\",\"stuck_count\":0,\"cycle_count\":4}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.merged <<<"$output")" = "0" ]
}

@test "--json: ledger written by ledger.sh is passed through; corrupt ledger is null" {
  local repo; repo=$(_make_repo r-ledger)
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 230 "do it"
  bash "$REPO_ROOT/hud/scripts/ledger.sh" park k5
  run _hud "$repo" --json
  [ "$(jq -r .ledger.lifetime_jobs <<<"$output")" = "230" ]
  [ "$(jq -r '.ledger.running[0].title' <<<"$output")" = "do it" ]
  [ "$(jq -c .ledger.parked <<<"$output")" = '[{"id":"k5"}]' ]
  echo 'garbage' > "$CCXP_LEDGER_FILE"
  run _hud "$repo" --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .ledger <<<"$output")" = "null" ]
}

@test "--json: ledger.threads counts threads by state (closed ones not counted); a v3 ledger has zeros" {
  local repo; repo=$(_make_repo r-threads)
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 230 "do it"
  run _hud "$repo" --json
  [ "$(jq -c .ledger.threads <<<"$output")" = '{"waiting":0,"open":0,"parked":0}' ]
  local L="$REPO_ROOT/hud/scripts/ledger.sh"
  bash "$L" thread add a --title A >/dev/null 2>&1
  bash "$L" thread add b --title B >/dev/null 2>&1
  bash "$L" thread add c --title C >/dev/null 2>&1
  bash "$L" thread add d --title D >/dev/null 2>&1
  bash "$L" thread ask a "Which?"
  bash "$L" thread state c parked
  bash "$L" thread state d closed
  run _hud "$repo" --json
  [ "$(jq -c .ledger.threads <<<"$output")" = '{"waiting":1,"open":1,"parked":1}' ]
}

@test "--json: last_input_at is the cache file mtime, 0 when there is none" {
  local repo; repo=$(_make_repo r-lastat)
  run _hud "$repo" --json
  [ "$(jq -r .last_input_at <<<"$output")" = "0" ]
  mkdir -p "$LAST_INPUT_STATE_DIR"; : > "$LAST_INPUT_STATE_DIR/sess1"
  touch -t 202601010000 "$LAST_INPUT_STATE_DIR/sess1"
  run _hud "$repo" --json
  [ "$(jq -r '.last_input_at > 1700000000' <<<"$output")" = "true" ]
}

# --- repo identity fields (repo_slug, repo_root, cwd, head, dirty, gh_account); `repo` keeps its name-only shape ---

# A gh config dir with a hosts.yml: $1 name, $2 user. Prints the dir. The token
# line proves the helper never prints it.
_gh_dir() {
  local d="$BATS_TEST_TMPDIR/$1"
  mkdir -p "$d"
  printf 'github.com:\n    users:\n        %s:\n            oauth_token: SECRET-TOKEN\n    git_protocol: ssh\n    user: %s\n    oauth_token: SECRET-TOKEN\n' "$2" "$2" > "$d/hosts.yml"
  printf '%s' "$d"
}

# Stand-in for direnv. $1 = shell body. Default (see setup) is "direnv blocked".
_fake_direnv() {
  printf '#!/usr/bin/env bash\n%s\n' "$1" > "$BATS_TEST_TMPDIR/fakebin/direnv"
  chmod +x "$BATS_TEST_TMPDIR/fakebin/direnv"
}

_commit() { git_identity "$1"; git -C "$1" commit -q --allow-empty -m init; }

@test "--json: a repo without a remote is named after its folder; repo_root and cwd are reported" {
  local repo; repo=$(_make_repo r-noremote)
  run _hud "$repo" --json
  [ "$(jq -r .repo <<<"$output")" = "r-noremote" ]
  [ "$(jq -r .repo_slug <<<"$output")" = "r-noremote" ]
  [ "$(jq -r .repo_root <<<"$output")" = "$(git -C "$repo" rev-parse --show-toplevel)" ]
  [ "$(jq -r .cwd <<<"$output")" = "$repo" ]
  [ "$(jq -r .head <<<"$output")" = "" ]
}

@test "--json: repo_slug is owner/name for https, scp-style, ssh-alias and ssh:// remotes (repo stays the name)" {
  local repo url; repo=$(_make_repo r-remotes)
  for url in https://example.com/acme/widgets.git git@example.com:acme/widgets.git git@github-alias:acme/widgets \
             ssh://git@example.com/acme/widgets.git https://example.com/acme/widgets/; do
    git -C "$repo" remote remove origin 2>/dev/null || true
    git -C "$repo" remote add origin "$url"
    run _hud "$repo" --json
    [ "$(jq -r .repo_slug <<<"$output")" = "acme/widgets" ]
    [ "$(jq -r .repo <<<"$output")" = "widgets" ]
  done
}

@test "--json: cwd in a subfolder still reports the repo root" {
  local repo; repo=$(_make_repo r-sub)
  mkdir -p "$repo/a/b"
  run _hud "$repo/a/b" --json
  [ "$(jq -r .repo_root <<<"$output")" = "$(git -C "$repo" rev-parse --show-toplevel)" ]
  [ "$(jq -r .cwd <<<"$output")" = "$repo/a/b" ]
}

@test "--json: dirty counts changed tracked files only, not untracked ones" {
  local repo; repo=$(_make_repo r-dirty)
  git_identity "$repo"
  echo one > "$repo/f1"; echo two > "$repo/f2"
  git -C "$repo" add f1 f2; git -C "$repo" commit -q -m init
  run _hud "$repo" --json
  [ "$(jq -r .dirty <<<"$output")" = "0" ]
  echo more >> "$repo/f1"
  echo new > "$repo/untracked"
  run _hud "$repo" --json
  [ "$(jq -r .dirty <<<"$output")" = "1" ]
  echo more >> "$repo/f2"
  run _hud "$repo" --json
  [ "$(jq -r .dirty <<<"$output")" = "2" ]
}

@test "--json: dirty is capped at 99" {
  local repo i; repo=$(_make_repo r-dirty-cap)
  git_identity "$repo"
  for i in $(seq 1 105); do echo x > "$repo/f$i"; done
  git -C "$repo" add . ; git -C "$repo" commit -q -m init
  for i in $(seq 1 105); do echo y >> "$repo/f$i"; done
  run _hud "$repo" --json
  [ "$(jq -r .dirty <<<"$output")" = "99" ]
}

@test "--json: the helper never writes to the repo (no index refresh)" {
  local repo; repo=$(_make_repo r-nowrite)
  git_identity "$repo"; echo a > "$repo/f"; git -C "$repo" add f; git -C "$repo" commit -q -m init
  touch -t 202001010000 "$repo/f"   # stat-dirty file: a plain `git status` would refresh the index
  local before; before=$(cksum < "$repo/.git/index")
  run _hud "$repo" --json
  [ ! -e "$repo/.git/index.lock" ]
  [ "$(cksum < "$repo/.git/index")" = "$before" ]
}

@test "--json: detached HEAD gives the short commit id in head and an empty branch" {
  local repo; repo=$(_make_repo r-detached-head)
  _commit "$repo"
  git -C "$repo" checkout -q --detach
  run _hud "$repo" --json
  [ "$(jq -r .branch <<<"$output")" = "" ]
  [ "$(jq -r .head <<<"$output")" = "$(git -C "$repo" rev-parse --short HEAD)" ]
  [ -n "$(jq -r .head <<<"$output")" ]
}

@test "--json: a linked worktree keeps the main repo's name and reports its own root" {
  local repo; repo=$(_make_repo r-wt-name)
  _commit "$repo"
  git -C "$repo" worktree add -q -b wt2 "$BATS_TEST_TMPDIR/wt2-dir"
  run _hud "$BATS_TEST_TMPDIR/wt2-dir" --json
  [ "$(jq -r .repo_slug <<<"$output")" = "r-wt-name" ]
  [ "$(jq -r .repo_root <<<"$output")" = "$(git -C "$BATS_TEST_TMPDIR/wt2-dir" rev-parse --show-toplevel)" ]
  [ "$(jq -r .worktree <<<"$output")" = "wt2-dir" ]
  [ "$(jq -r .branch <<<"$output")" = "wt2" ]
}

@test "--json: outside a git repo the repo identity fields are null, repo is the folder name, cwd is reported" {
  local d="$BATS_TEST_TMPDIR/not-a-repo"; mkdir -p "$d"
  run _hud "$d" --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .repo <<<"$output")" = "not-a-repo" ]
  [ "$(jq -r .repo_slug <<<"$output")" = "null" ]
  [ "$(jq -r .repo_root <<<"$output")" = "null" ]
  [ "$(jq -r .dirty <<<"$output")" = "null" ]
  [ "$(jq -r .gh_account <<<"$output")" = "null" ]
  [ "$(jq -r .head <<<"$output")" = "" ]
  [ "$(jq -r .cwd <<<"$output")" = "$d" ]
  [ "$(jq -r .branch <<<"$output")" = "" ]
}

@test "--json: the fields follow the cwd the helper is given, not the process cwd" {
  local a b; a=$(_make_repo r-follow-a); b=$(_make_repo r-follow-b)
  git -C "$b" checkout -q -b other
  cd "$a"
  run _hud "$b" --json
  [ "$(jq -r .repo <<<"$output")" = "r-follow-b" ]
  [ "$(jq -r .branch <<<"$output")" = "other" ]
  run bash -c "cd '$b' && echo '{}' | bash '$HUD' --json"
  [ "$(jq -r .repo <<<"$output")" = "r-follow-b" ]
}

@test "--json: gh_account comes from the .envrc GH_CONFIG_DIR and its hosts.yml, never the token" {
  local repo gh; repo=$(_make_repo r-gh); gh=$(_gh_dir gh-work work-user)
  printf 'export GH_CONFIG_DIR="%s"\n' "$gh" > "$repo/.envrc"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "work-user" ]
  [[ "$output" != *SECRET-TOKEN* ]]
}

@test "--json: gh_account expands \$HOME and ~, and follows source_up_if_exists to a parent .envrc" {
  local gh; gh=$(_gh_dir home/.config/gh-up up-user)
  export HOME="$BATS_TEST_TMPDIR/home"
  local parent="$BATS_TEST_TMPDIR/ws"; mkdir -p "$parent"
  printf 'export GH_CONFIG_DIR=$HOME/.config/gh-up\n' > "$parent/.envrc"
  local repo="$parent/child"; mkdir -p "$repo/dev/TODO"; git -C "$repo" init -q -b main
  printf 'source_up_if_exists\n' > "$repo/.envrc"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "up-user" ]
  printf 'export GH_CONFIG_DIR=~/.config/gh-up # comment\n' > "$parent/.envrc"
  CCXP_HUD_CACHE_TTL=0 run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "up-user" ]
  printf 'export GH_CONFIG_DIR=${HOME}/.config/gh-up\n' > "$parent/.envrc"
  CCXP_HUD_CACHE_TTL=0 run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "up-user" ]
}

@test "--json: a child .envrc without source_up hides the parent's GH_CONFIG_DIR (direnv semantics)" {
  local gh def parent repo; gh=$(_gh_dir gh-parent parent-user); def=$(_gh_dir xdg/gh default-user)
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
  parent="$BATS_TEST_TMPDIR/ws2"; mkdir -p "$parent"
  printf 'export GH_CONFIG_DIR=%s\n' "$gh" > "$parent/.envrc"
  repo="$parent/child"; mkdir -p "$repo/dev/TODO"; git -C "$repo" init -q -b main
  printf 'export FOO=1\n' > "$repo/.envrc"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "default-user" ]
}

@test "--json: unresolvable GH_CONFIG_DIR values (other variables, command substitution) fall back to the default config" {
  local repo def; repo=$(_make_repo r-gh-unknown); def=$(_gh_dir xdg/gh default-user)
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
  printf 'export GH_CONFIG_DIR=$(pwd)/x\n' > "$repo/.envrc"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "default-user" ]
  printf 'export GH_CONFIG_DIR=$OTHER/x\n' > "$repo/.envrc"
  CCXP_HUD_CACHE_TTL=0 run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "default-user" ]
}

@test "--json: no .envrc uses the default gh config; no hosts.yml at all gives null" {
  local repo; repo=$(_make_repo r-gh-default)
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "null" ]
  _gh_dir xdg/gh default-user >/dev/null
  CCXP_HUD_CACHE_TTL=0 run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "default-user" ]
}

@test "--json: hosts.yml with several hosts prefers github.com" {
  local repo gh; repo=$(_make_repo r-gh-hosts); gh="$BATS_TEST_TMPDIR/gh-multi"; mkdir -p "$gh"
  printf 'ghe.example.com:\n    user: enterprise-user\ngithub.com:\n    git_protocol: ssh\n    user: "public-user"\n' > "$gh/hosts.yml"
  printf 'export GH_CONFIG_DIR=%s\n' "$gh" > "$repo/.envrc"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "public-user" ]
}

@test "--json: direnv's answer wins over the .envrc parse, and the launch GH_CONFIG_DIR does not leak into it" {
  local repo launch via envrc; repo=$(_make_repo r-gh-direnv)
  launch=$(_gh_dir gh-launch launch-user); via=$(_gh_dir gh-via-direnv direnv-user); envrc=$(_gh_dir gh-envrc envrc-user)
  printf 'export GH_CONFIG_DIR=%s\n' "$envrc" > "$repo/.envrc"
  _fake_direnv 'if [ -n "${GH_CONFIG_DIR:-}" ]; then echo "$GH_CONFIG_DIR"; else echo "'"$via"'"; fi'
  GH_CONFIG_DIR="$launch" run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "direnv-user" ]
}

@test "--json: a failing or blocked direnv falls back to the .envrc parse" {
  local repo envrc; repo=$(_make_repo r-gh-blocked); envrc=$(_gh_dir gh-envrc2 envrc-user)
  printf 'export GH_CONFIG_DIR=%s\n' "$envrc" > "$repo/.envrc"
  _fake_direnv 'echo "direnv: error blocked" >&2; exit 1'
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "envrc-user" ]
}

@test "--json: the gh account is cached per root for the TTL, and TTL 0 disables the cache" {
  local repo a b; repo=$(_make_repo r-gh-cache); a=$(_gh_dir gh-a user-a); b=$(_gh_dir gh-b user-b)
  printf 'export GH_CONFIG_DIR=%s\n' "$a" > "$repo/.envrc"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "user-a" ]
  [ -n "$(ls "$CCXP_HUD_CACHE_DIR")" ]
  printf 'export GH_CONFIG_DIR=%s\n' "$b" > "$repo/.envrc"
  run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "user-a" ]
  CCXP_HUD_CACHE_TTL=0 run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "user-b" ]
  # An expired entry is recomputed.
  CCXP_HUD_CACHE_TTL=1 run _hud "$repo" --json
  sleep 2
  printf 'export GH_CONFIG_DIR=%s\n' "$a" > "$repo/.envrc"
  CCXP_HUD_CACHE_TTL=1 run _hud "$repo" --json
  [ "$(jq -r .gh_account <<<"$output")" = "user-a" ]
}

@test "--json: a different root never reads another root's cache entry" {
  local r1 r2 a b; r1=$(_make_repo r-gh-c1); r2=$(_make_repo r-gh-c2); a=$(_gh_dir gh-c-a user-a); b=$(_gh_dir gh-c-b user-b)
  printf 'export GH_CONFIG_DIR=%s\n' "$a" > "$r1/.envrc"
  printf 'export GH_CONFIG_DIR=%s\n' "$b" > "$r2/.envrc"
  run _hud "$r1" --json
  [ "$(jq -r .gh_account <<<"$output")" = "user-a" ]
  run _hud "$r2" --json
  [ "$(jq -r .gh_account <<<"$output")" = "user-b" ]
}

@test "hud-lib: sl-run-timeout kills a slow command and returns non-zero" {
  run bash -c "source '$SCRIPT'; PATH=/usr/bin:/bin; start=\$(date +%s); sl-run-timeout 1 sleep 5; rc=\$?; echo rc=\$rc t=\$(( \$(date +%s) - start ))"
  [[ "$output" == *"rc="* ]]
  [[ "$output" != *"rc=0"* ]]
  [[ "$output" =~ t=[0-3]$ ]]
}

# The mod shows green READY when ledger.running is empty and yellow WORKING (N) otherwise
# (jobState in hud/model.ts); this pins the count it reads: 1 job, 2 jobs, back to 0.
@test "--json: ledger.running length is 0 when all jobs finished, N while N run" {
  local repo; repo=$(_make_repo r-jobstate)
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 230 "first"
  run _hud "$repo" --json
  [ "$(jq -r '.ledger.running | length' <<<"$output")" = "1" ]
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 231 "second"
  run _hud "$repo" --json
  [ "$(jq -r '.ledger.running | length' <<<"$output")" = "2" ]
  bash "$REPO_ROOT/hud/scripts/ledger.sh" finish 230
  bash "$REPO_ROOT/hud/scripts/ledger.sh" finish 231
  run _hud "$repo" --json
  [ "$(jq -r '.ledger.running | length' <<<"$output")" = "0" ]
  [ "$(jq -r '.ledger.lifetime_jobs' <<<"$output")" = "231" ]
}

@test "--json: ledger.running rows carry flags (the HUD tells autopilot cycles from other jobs by them)" {
  local repo; repo=$(_make_repo r-flags)
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 596 "autopilot cycle" --flags autopilot
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 597 "plain job"
  run _hud "$repo" --json
  [ "$(jq -r '.ledger.running[] | select(.job == 596) | .flags' <<<"$output")" = "autopilot" ]
  [ "$(jq -r '.ledger.running[] | select(.job == 597) | .flags' <<<"$output")" = "" ]
}

@test "--json: queue is null without queue.md and carries the breakdown with one" {
  local repo; repo=$(_make_repo r-queue)
  run _hud "$repo" --json
  [ "$(jq -r .queue <<<"$output")" = "null" ]
  printf -- '# Q\n\n- [T20260101-000001](T20260101-000001-a.md): a\n- [T20260101-000002](T20260101-000002-b.md): b\n' > "$repo/dev/TODO/queue.md"
  printf -- '---\nstatus: Blocked by T20260101-000001\n---\n# T20260101-000001: a\n' > "$repo/dev/TODO/T20260101-000001-a.md"
  # the default is the default branch; this repo has no origin, so it falls back to the working tree and says so
  run _hud "$repo" --json
  [ "$(jq -c .queue <<<"$output")" = '{"total":2,"ready":1,"blocked":1,"epic":0,"claimed":0,"apholds":0,"source":"working-tree","fallback":true}' ] || { echo "$output"; false; }
  # the explicit working-tree opt-in reads this clone with no extra keys
  HUD_STDIN_EXTRA=',"queue_source":"working-tree"' run _hud "$repo" --json
  [ "$(jq -c .queue <<<"$output")" = '{"total":2,"ready":1,"blocked":1,"epic":0,"claimed":0,"apholds":0}' ] || { echo "$output"; false; }
  # no high watermark any more (owner decision d190: the TREND one-liner replaces it)
  [ "$(jq -c '.queue | has("hwm")' <<<"$output")" = 'false' ]
}

@test "--json: ledger.stats (jobs started in the last 24h vs the lifetime average per day) comes from ledger.sh's start log; no total-jobs key beyond lifetime_jobs" {
  local repo; repo=$(_make_repo r-jobstats)
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 230 "a"
  bash "$REPO_ROOT/hud/scripts/ledger.sh" start 231 "b"
  run _hud "$repo" --json
  [ "$(jq -c '.ledger.stats | keys' <<<"$output")" = '["approx","avg_approx","avg_jobs_day","jobs_24h","trend"]' ]
  [ "$(jq -r '.ledger.stats.jobs_24h' <<<"$output")" = "2" ]
  [ "$(jq -r '.ledger.stats.approx' <<<"$output")" = "false" ]
  # a ledger without a start log and without jobs has no stats key at all
  echo '{"schema":3,"lifetime_jobs":0,"running":[]}' > "$CCXP_LEDGER_FILE"
  unlink "${CCXP_LEDGER_FILE%.json}-starts.log"
  run _hud "$repo" --json
  [ "$(jq -r '.ledger | has("stats")' <<<"$output")" = "false" ]
}

# ---------------------------------------------------------------------------
# autopilot 24h progress + lifetime average (autopilot.stats)
# ---------------------------------------------------------------------------

@test "--json: autopilot.stats carries the rolling 24h counts, the average and the trend" {
  local repo; repo=$(_make_repo r-stats)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 90)\",\"lifetime_started_at\":\"$(date -u -d '4 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-4d +%Y-%m-%dT%H:%M:%SZ)\",\"lifetime_cycles\":20,\"lifetime_merged\":8,\"stuck_count\":0,\"cycle_count\":3}"
  printf '{"ts":"%s","outcome":"progress","merged":3,"task":""}\n{"ts":"%s","outcome":"idle","merged":0,"task":""}\n' "$(_iso_ago 30)" "$(_iso_ago 10)" > "$repo/dev/.autopilot-history.jsonl"
  run _hud "$repo" --json
  [ "$(jq -r '.autopilot.stats | [.has_history, .merged_24h, .cycles_24h, .avg_merged_24h, .trend] | join(",")' <<<"$output")" = "true,3,2,2,up" ]
}

@test "--json: autopilot.stats is baseline-only (no history yet) and null with nothing to show" {
  local repo; repo=$(_make_repo r-stats-base)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 90)\",\"stuck_count\":0,\"cycle_count\":10,\"merged_count\":4}"
  run _hud "$repo" --json
  [ "$(jq -r '.autopilot.stats.has_history' <<<"$output")" = false ]
  [ "$(jq -r '.autopilot.stats.avg_merged_24h' <<<"$output")" = 4 ]
  # no log and no recorded cycle inside the window: the 24h number is an exact zero, never absent
  [ "$(jq -r '.autopilot.stats | [.approx, .merged_24h, .cycles_24h] | join(",")' <<<"$output")" = "false,0,0" ]
  local repo2; repo2=$(_make_repo r-stats-none)
  _state "$repo2" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 5)\",\"stuck_count\":0,\"cycle_count\":0}"
  run _hud "$repo2" --json
  [ "$(jq -r '.autopilot.stats' <<<"$output")" = null ]
}

@test "--json: autopilot.stats without a log but with a recent cycle carries the calendar-day counters as approx" {
  local repo; repo=$(_make_repo r-stats-approx)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 90)\",\"stuck_count\":0,\"cycle_count\":10,\"merged_count\":4,\"last_cycle_at\":\"$(_iso_ago 30)\",\"cycles_today\":2,\"merges_today\":1}"
  run _hud "$repo" --json
  [ "$(jq -r '.autopilot.stats | [.has_history, .approx, .merged_24h, .cycles_24h] | join(",")' <<<"$output")" = "false,true,1,2" ]
}

@test "--json: a malformed history file or an AP-off repo never breaks the helper" {
  local repo; repo=$(_make_repo r-stats-bad)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 90)\",\"stuck_count\":0,\"cycle_count\":2,\"merged_count\":1}"
  printf 'garbage\n{{{\n' > "$repo/dev/.autopilot-history.jsonl"
  run _hud "$repo" --json
  [ "$(jq -r '.autopilot.status' <<<"$output")" = on ]
  [ "$(jq -r '.autopilot.stats.has_history' <<<"$output")" = false ]
  local off; off=$(_make_repo r-stats-off)
  printf '{"ts":"%s","outcome":"progress","merged":1,"task":""}\n' "$(_iso_ago 5)" > "$off/dev/.autopilot-history.jsonl"
  run _hud "$off" --json
  [ "$(jq -r '.autopilot' <<<"$output")" = null ]
}

@test "reply, render and the HUD input list the same rows of one ledger" {
  local repo L out refs; repo=$(_make_repo r-agree); L="$REPO_ROOT/hud/scripts/ledger.sh"
  bash "$L" start 230 "do it" --context /c/230.md
  bash "$L" next add "ask me" --context /c/n.md
  bash "$L" park k5 --title "later" --context /c/p.md
  run _hud "$repo" --json
  refs=$(jq -r '[(.ledger.running[] | "r\(.job)"), (.ledger.parked[] | .id)] | sort | .[]' <<<"$output")
  [ "$refs" = "$(printf 'k5\nr230')" ]
  run bash "$L" reply
  bash "$L" check - <<<"$output"
  bash "$L" check - <<<"$(bash "$L" render | sed 's/\*\*//g')"
  grep -q "do it" "$(dirname "$CCXP_LEDGER_FILE")/ledger.md"
  grep -q "k5 later" <<<"$(bash "$L" reply)"
}

# ---- ap_config: the autopilot's effective max_dop (T20261124-239428) ----

_cfg() { printf '%s' "$2" > "$1/dev/.autopilot-config.json"; }

@test "--json: ap_config is null with the autopilot off and no config file" {
  local repo; repo=$(_make_repo r-cfg-none)
  run _hud "$repo" --json
  [ "$(jq -r .ap_config <<<"$output")" = "null" ]
}

@test "--json: autopilot on without a config file shows the default max_dop (source default, file false)" {
  local repo; repo=$(_make_repo r-cfg-default)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 30)\",\"stuck_count\":0,\"cycle_count\":1}"
  run _hud "$repo" --json
  [ "$(jq -r .ap_config.source <<<"$output")" = "default" ]
  [ "$(jq -r .ap_config.file <<<"$output")" = "false" ]
  [ "$(jq -r '.ap_config.max_dop | type' <<<"$output")" = "number" ]
}

@test "--json: a config override is the effective value, as the autopilot script reports it (500 -> its clamp)" {
  local repo; repo=$(_make_repo r-cfg-over)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 30)\",\"stuck_count\":0,\"cycle_count\":1}"
  _cfg "$repo" '{"max_dop":8}'
  run _hud "$repo" --json
  [ "$(jq -r .ap_config.max_dop <<<"$output")" = "8" ]
  [ "$(jq -r .ap_config.source <<<"$output")" = "override" ]
  [ "$(jq -r .ap_config.file <<<"$output")" = "true" ]
  _cfg "$repo" '{"max_dop":500}'
  run _hud "$repo" --json
  [ "$(jq -r .ap_config.max_dop <<<"$output")" = "16" ]
}

@test "--json: autopilot off but a config file exists still reports it; a broken file falls back to the default" {
  local repo; repo=$(_make_repo r-cfg-off)
  _cfg "$repo" '{"max_dop":8}'
  run _hud "$repo" --json
  [ "$(jq -r .autopilot <<<"$output")" = "null" ]
  [ "$(jq -r .ap_config.max_dop <<<"$output")" = "8" ]
  _cfg "$repo" 'not json'
  run _hud "$repo" --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .ap_config.source <<<"$output")" = "default" ]
}

@test "sl-autopilot-config: reserved_slots is read from the autopilot script; null while an older script lacks the key" {
  local repo; repo=$(_make_repo r-cfg-res)
  export CCXP_HUD_CACHE_TTL=0 # the fake scripts below answer for the same repo and config: no cache
  _cfg "$repo" '{"max_dop":8}'
  # The real script reports the key (the effective reserved slots), so it is a number.
  run bash -c "source '$SCRIPT'; sl-autopilot-config '$repo' ''"
  [ "$(jq -r .max_dop <<<"$output")" = "8" ]
  [ "$(jq -r '.reserved_slots | type' <<<"$output")" = "number" ]
  local fake="$BATS_TEST_TMPDIR/plugin"
  mkdir -p "$fake/hud/scripts" "$fake/autopilot/scripts"
  cp "$REPO_ROOT"/hud/scripts/*.sh "$fake/hud/scripts/"
  # An older autopilot script without the key.
  cat > "$fake/autopilot/scripts/autopilot-state.sh" <<'STUB'
#!/usr/bin/env bash
echo '{"file":"x","settings":{"max_dop":{"value":8,"source":"override","default":1,"range":"1-16"}}}'
STUB
  run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''"
  [ "$(jq -r .reserved_slots <<<"$output")" = "null" ]
  # A script that reports the key.
  cat > "$fake/autopilot/scripts/autopilot-state.sh" <<'STUB'
#!/usr/bin/env bash
echo '{"file":"x","settings":{"max_dop":{"value":16,"source":"override","default":3,"range":"3-16"},"reserved_slots":{"value":2,"source":"default","default":2,"range":"0-8"}}}'
STUB
  run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''"
  [ "$(jq -r .max_dop <<<"$output")" = "16" ]
  [ "$(jq -r .reserved_slots <<<"$output")" = "2" ]
}

@test "sl-autopilot-config: a failing or garbage autopilot script prints nothing and never fails" {
  local repo; repo=$(_make_repo r-cfg-bad)
  export CCXP_HUD_CACHE_TTL=0
  _cfg "$repo" '{"max_dop":8}'
  local fake="$BATS_TEST_TMPDIR/plugin2"
  mkdir -p "$fake/hud/scripts" "$fake/autopilot/scripts"
  cp "$REPO_ROOT"/hud/scripts/*.sh "$fake/hud/scripts/"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$fake/autopilot/scripts/autopilot-state.sh"
  run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '#!/usr/bin/env bash\necho garbage\n' > "$fake/autopilot/scripts/autopilot-state.sh"
  run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "sl-autopilot-config: the answer is cached while the config file is unchanged and refreshed when it changes" {
  local repo; repo=$(_make_repo r-cfg-cache)
  _cfg "$repo" '{"max_dop":8}'
  export CCXP_HUD_CACHE_DIR="$BATS_TEST_TMPDIR/cfg-cache"
  local fake="$BATS_TEST_TMPDIR/plugin3"
  mkdir -p "$fake/hud/scripts" "$fake/autopilot/scripts"
  cp "$REPO_ROOT"/hud/scripts/*.sh "$fake/hud/scripts/"
  cat > "$fake/autopilot/scripts/autopilot-state.sh" <<'STUB'
#!/usr/bin/env bash
echo x >> "$HUD_TEST_CALLS"
echo '{"settings":{"max_dop":{"value":8,"source":"override"}}}'
STUB
  export HUD_TEST_CALLS="$BATS_TEST_TMPDIR/calls"
  run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''; sl-autopilot-config '$repo' ''"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/calls")" -eq 1 ]
  _cfg "$repo" '{"max_dop":12}'   # the config changed (even within the same second): recomputed
  run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/calls")" -eq 2 ]
  printf '# upgraded\n' >> "$fake/autopilot/scripts/autopilot-state.sh"   # the autopilot script changed: recomputed
  run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/calls")" -eq 3 ]
  CCXP_HUD_CACHE_TTL=0 run bash -c "source '$fake/hud/scripts/hud-lib.sh'; sl-autopilot-config '$repo' ''; sl-autopilot-config '$repo' ''"
  [ "$(wc -l < "$BATS_TEST_TMPDIR/calls")" -eq 5 ]
}

@test "--json: autopilot.busy_routine leaves out cycles marked urgent (they run in the reserved slots); legacy marks count as routine" {
  local repo; repo=$(_make_repo r-routine)
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1,\"slots\":{\"1\":{\"task\":null,\"since\":\"$(_iso_ago 5)\"},\"2\":{\"task\":null,\"since\":\"$(_iso_ago 6)\"},\"3\":{\"task\":null,\"since\":\"$(_iso_ago 7)\",\"urgent\":true}}}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy_slots <<<"$output")" = "3" ]
  [ "$(jq -r .autopilot.busy_routine <<<"$output")" = "2" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1,\"busy_since\":\"$(_iso_ago 5)\"}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy_routine <<<"$output")" = "1" ]
  _state "$repo" "{\"schema\":2,\"status\":\"on\",\"started_at\":\"$(_iso_ago 300)\",\"stuck_count\":0,\"cycle_count\":1}"
  run _hud "$repo" --json
  [ "$(jq -r .autopilot.busy_routine <<<"$output")" = "0" ]
}

@test "sl-autopilot-config: a corrupt cache entry is ignored and recomputed, never passed on" {
  local repo; repo=$(_make_repo r-cfg-corrupt)
  _cfg "$repo" '{"max_dop":8}'
  export CCXP_HUD_CACHE_DIR="$BATS_TEST_TMPDIR/cfg-cache2"
  run bash -c "source '$SCRIPT'; sl-autopilot-config '$repo' ''"
  [ "$(jq -r .max_dop <<<"$output")" = "8" ]
  local f; f=$(ls "$CCXP_HUD_CACHE_DIR"/ap-config-*)
  local stamp sig; stamp=$(date +%s)
  sig=$(cut -f3 "$f")
  printf '%s\t%s\t%s\t%s\n' "$stamp" "$repo" "$sig" 'not json {' > "$f"
  run bash -c "source '$SCRIPT'; sl-autopilot-config '$repo' ''"
  [ "$(jq -r .max_dop <<<"$output")" = "8" ]
}
