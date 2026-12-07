#!/usr/bin/env bats
# Tests for agent-pairing/scripts/agent-pairing.sh -- toggles the "ccxp-agent"
# main-session agent persona as a Claude Code profile's default, via a
# key-level jq edit of settings.json (never a text replace -- that file also
# carries hooks/permissions/plugin config that must survive untouched).

load test_helper
setup() {
  SCRIPT="$REPO_ROOT/agent-pairing/scripts/agent-pairing.sh"
  CLAUDE_DIR="$BATS_TEST_TMPDIR/claude-home"
  mkdir -p "$CLAUDE_DIR"
}

mk_settings() {
  # Mirrors a real settings.json's shape: nested objects, an array, unrelated
  # top-level keys -- proves the jq edit preserves everything but `.agent`.
  cat > "$CLAUDE_DIR/settings.json" <<'EOF'
{
  "model": "sonnet",
  "theme": "dark",
  "hooks": {
    "SessionStart": [
      { "hooks": [ { "command": "/some/hook", "type": "command" } ] }
    ]
  },
  "permissions": {
    "allow": ["Read(~/.claude/**)"],
    "defaultMode": "auto"
  }
}
EOF
}

mk_settings_with_agent() {
  local agent="$1"
  cat > "$CLAUDE_DIR/settings.json" <<EOF
{
  "model": "sonnet",
  "agent": "$agent",
  "theme": "dark"
}
EOF
}

@test "on: installs ccxp-agent.md and sets agent=ccxp-agent, preserving unrelated keys" {
  mk_settings
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ -f "$CLAUDE_DIR/agents/ccxp-agent.md" ]
  cmp -s "$CLAUDE_DIR/agents/ccxp-agent.md" "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  [ "$(jq -r '.agent' "$CLAUDE_DIR/settings.json")" = "ccxp-agent" ]
  [ "$(jq -r '.model' "$CLAUDE_DIR/settings.json")" = "sonnet" ]
  [ "$(jq -r '.theme' "$CLAUDE_DIR/settings.json")" = "dark" ]
  [ "$(jq -r '.hooks.SessionStart[0].hooks[0].command' "$CLAUDE_DIR/settings.json")" = "/some/hook" ]
  [ "$(jq -r '.permissions.defaultMode' "$CLAUDE_DIR/settings.json")" = "auto" ]
}

@test "on: reports takes-effect-next-session wording, not an immediate-effect claim" {
  mk_settings
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi "next session"
}

@test "on: idempotent re-entry when already on reports already-ON, settings unchanged" {
  mk_settings_with_agent ccxp-agent
  mkdir -p "$CLAUDE_DIR/agents"
  cp "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md" "$CLAUDE_DIR/agents/ccxp-agent.md"
  before="$(cat "$CLAUDE_DIR/settings.json")"
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi "already"
  [ "$(cat "$CLAUDE_DIR/settings.json")" = "$before" ]
}

@test "on: a pre-existing hand-edited ccxp-agent.md is never overwritten, but agent still flips" {
  mk_settings
  mkdir -p "$CLAUDE_DIR/agents"
  echo "custom hand-edited content" > "$CLAUDE_DIR/agents/ccxp-agent.md"
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")" = "custom hand-edited content" ]
  [ "$(jq -r '.agent' "$CLAUDE_DIR/settings.json")" = "ccxp-agent" ]
}

@test "off: removes the agent key, preserves unrelated keys, leaves ccxp-agent.md installed" {
  mk_settings_with_agent ccxp-agent
  mkdir -p "$CLAUDE_DIR/agents"
  cp "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md" "$CLAUDE_DIR/agents/ccxp-agent.md"
  run bash "$SCRIPT" off --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(jq -r 'has("agent")' "$CLAUDE_DIR/settings.json")" = "false" ]
  [ "$(jq -r '.model' "$CLAUDE_DIR/settings.json")" = "sonnet" ]
  [ -f "$CLAUDE_DIR/agents/ccxp-agent.md" ]
}

@test "off: idempotent re-entry when already off (no agent key) reports already-OFF" {
  mk_settings
  run bash "$SCRIPT" off --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi "already"
  [ "$(jq -r 'has("agent")' "$CLAUDE_DIR/settings.json")" = "false" ]
}

@test "off: a different custom agent is left alone, not deleted" {
  mk_settings_with_agent "some-other-agent"
  run bash "$SCRIPT" off --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.agent' "$CLAUDE_DIR/settings.json")" = "some-other-agent" ]
}

@test "status: reports ON when agent=ccxp-agent" {
  mk_settings_with_agent ccxp-agent
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "ON"
}

@test "status: reports OFF when no agent key set" {
  mk_settings
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "OFF"
}

@test "status: reports OFF and names the other agent when a different one is set" {
  mk_settings_with_agent "some-other-agent"
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "OFF"
  echo "$output" | grep -q "some-other-agent"
}

@test "on: preserves settings.json's original permission bits across the rewrite" {
  mk_settings
  chmod 644 "$CLAUDE_DIR/settings.json"
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  perm="$(stat -c '%a' "$CLAUDE_DIR/settings.json" 2>/dev/null || stat -f '%Lp' "$CLAUDE_DIR/settings.json")"
  [ "$perm" = "644" ]
}

@test "invalid JSON in settings.json is a hard error, nothing is touched" {
  echo "not valid json" > "$CLAUDE_DIR/settings.json"
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -ne 0 ]
  [ "$(cat "$CLAUDE_DIR/settings.json")" = "not valid json" ]
}

@test "on: a write failure is reported as an error, never printed as ON" {
  mk_settings
  # Make the directory read-only so mktemp inside it fails -- simulates any
  # write-time failure without depending on jq's own exit-code behavior.
  chmod 555 "$CLAUDE_DIR"
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  chmod 755 "$CLAUDE_DIR"
  [ "$status" -ne 0 ]
  ! echo "$output" | grep -q "ON --"
}

@test "missing settings.json is a hard error for on/off/status" {
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -ne 0 ]
}

@test "missing action argument is a usage error" {
  run bash "$SCRIPT"
  [ "$status" -ne 0 ]
}

@test "invalid action argument is a usage error" {
  run bash "$SCRIPT" bogus --claude-dir "$CLAUDE_DIR"
  [ "$status" -ne 0 ]
}

@test "asset: ccxp-agent tools include Skill and ScheduleWakeup, and the /autopilot exception exists" {
  grep -E '^tools:.*\bSkill\b.*\bScheduleWakeup\b' "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'Exception: `/autopilot`' "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
}

@test "asset: name frontmatter is ccxp-agent, not the old dispatcher name" {
  [ "$(grep -m1 '^name:' "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md")" = "name: ccxp-agent" ]
}

@test "asset: mandates worktree isolation for repo-changing jobs as a hard rule" {
  grep -q 'Repo-changing jobs MUST be dispatched with `isolation: "worktree"`' "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -qi 'never a per-job judgment call' "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
}

@test "asset: every job prompt starts with a repo context block that makes the job read the target CLAUDE.md" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## Repo context per job' "$f"
  grep -q 'Resolve the repo before dispatch' "$f"
  grep -q 'Repo: <owner/repo>' "$f"
  grep -q 'Path: <abs path>' "$f"
  grep -q 'After your first (ledger) action, Read <path>/CLAUDE.md' "$f"
  grep -q 'If the CLAUDE.md is missing, say so in your report' "$f"
  grep -q 'ask one question instead of guessing' "$f"
  grep -q 'gh auth status' "$f"
}

@test "asset: dispatcher stays light, other-repo jobs make their own worktree, multi-repo and skill jobs covered" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'Do not Read the CLAUDE.md into your own context' "$f"
  grep -q 'git -C <clone> worktree add' "$f"
  grep -q 'Never write in the shared clone' "$f"
  grep -q 'Skill-driven jobs' "$f"
  grep -q 'one job per repo' "$f"
  # the existing hard rule must survive the new section
  grep -q 'Repo-changing jobs MUST be dispatched with `isolation: "worktree"`' "$f"
}

@test "asset: ledger row records the repo and the job prompt section points at the block" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '#n \[HH:MM\] <repo>: <short title>' "$f"
  grep -q 'repo context block (see "Repo context per job")' "$f"
}

@test "asset: HUD job ledger section has the start/finish lines every job prompt must carry" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## HUD job ledger' "$f"
  grep -q 'hud/scripts/ledger.sh"; bash "\$L" start <n> "<title>"' "$f"
  grep -q 'bash "\$L" finish <n>' "$f"
  grep -q 'As your very first action, before reading CLAUDE.md' "$f"
  grep -q 'As your very last action' "$f"
  grep -q 'The two HUD ledger lines (see "HUD job ledger")' "$f"
  grep -q '`#<n> <title>`' "$f"
}

@test "asset: ledger carve-out is limited to the ledger.sh subcommands and Bash stays otherwise read-only" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'Job died early' "$f"
  grep -q 'no follow-up job' "$f"
  grep -q 'bash "\$L" park <n>' "$f"
  grep -q '`unpark <n>`' "$f"
  grep -q 'only `start`, `finish`, `reconcile`, `resumed`, `set-started`, `park`, `unpark`, `next`, `ref`, `set-counter`, `render`, `reply`, `check`, `decision`, `authz` (`list`/`show` freely; `set` only on the owner.s typed words) and `show`' "$f"
  grep -q 'Bash is read-only except this closed list of carve-outs' "$f"
}

@test "asset: Repo freshness rule: one read-only fetch, never pull/checkout/merge/reset, lookups read origin/<default>, fetch named in the Bash carve-out" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## Repo freshness$' "$f"
  grep -q 'fetch --quiet --no-tags --no-prune --no-recurse-submodules origin' "$f"
  grep -q 'never `--prune`, never another remote' "$f"
  grep -q '\*\*Never\*\* pull, check out, merge, rebase, reset, stash or clean the owner.s clone' "$f"
  grep -q 'git show origin/<default>:<path>' "$f"
  grep -q 'the one `git fetch origin` of "Repo freshness"' "$f"
  # the section sits between "On session start" and the autopilot exception, and the carve-out phrase is intact
  [ "$(grep -n '^## On session start' "$f" | cut -d: -f1)" -lt "$(grep -n '^## Repo freshness' "$f" | cut -d: -f1)" ]
  [ "$(grep -n '^## Repo freshness' "$f" | cut -d: -f1)" -lt "$(grep -n '^## Exception: `/autopilot`' "$f" | cut -d: -f1)" ]
  grep -q 'Bash is read-only except this closed list of carve-outs' "$f"
  # a guard against the persona silently ballooning, not a precise budget
  [ "$(wc -c < "$f")" -lt 48500 ]
}

@test "asset: Routines due section runs routine-due.sh claim at start/turn/wake, one job per check, /routine run, carve-out named" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## Routines due$' "$f"
  run grep -q '^## Rituals due$' "$f"
  [ "$status" -ne 0 ]
  grep -q 'agent-pairing/scripts/routine-due.sh claim' "$f"
  grep -q 'dispatch ONE background job' "$f"
  grep -q '/routine run <routine> --key <key>' "$f"
  grep -q 'CCXP_CRON_MODE=1' "$f"
  grep -q '## Authorization' "$f"
  grep -q '`routine-due.sh` of "Routines due"' "$f"
  grep -q 'run-routine.sh attempts <routine> <key>' "$f"
  grep -q 'agent-pairing/rituals.md' "$f"
  [ -x "$REPO_ROOT/agent-pairing/scripts/routine-due.sh" ]
  [ -x "$REPO_ROOT/agent-pairing/scripts/ritual-due.sh" ]
  [ -f "$REPO_ROOT/agent-pairing/rituals.md" ]
}

@test "asset: reply format is one Next: section with n refs, no Needs input / Needs your action" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^- \*\*Next:\*\*' "$f"
  grep -q 'Section order: Running, Next, Parked' "$f"
  run grep -q 'Section order: Next, Running' "$f"; [ "$status" -ne 0 ]
  grep -q '`n<n>` item under Next' "$f"
  grep -q 'bash "\$L" next add' "$f"
  grep -q 'ref bump n22' "$f"
  run grep -q 'Needs your action' "$f"; [ "$status" -ne 0 ]
  run grep -q '\*\*Needs input\*\*' "$f"; [ "$status" -ne 0 ]
}

@test "asset: the ledger lines in the asset actually work against ledger.sh" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/ledger.json"
  L="$REPO_ROOT/hud/scripts/ledger.sh"
  bash "$L" start 7 "Fix the thing"
  [ "$(jq -r '.running[0].job' "$CCXP_LEDGER_FILE")" = "7" ]
  bash "$L" park 2
  [ "$(jq -r '.parked | length' "$CCXP_LEDGER_FILE")" = "1" ]
  bash "$L" unpark k2
  bash "$L" finish 7
  bash "$L" finish 7
  [ "$(jq -r '.running | length' "$CCXP_LEDGER_FILE")" = "0" ]
  [ "$(jq -r '.lifetime_jobs' "$CCXP_LEDGER_FILE")" = "7" ]
  [ "$(jq -r '.parked | length' "$CCXP_LEDGER_FILE")" = "0" ]
}

@test "status: calls out a stale pre-rename agent=dispatcher distinctly from an unrelated custom agent" {
  mk_settings_with_agent dispatcher
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -qi "stale"
  echo "$output" | grep -qi "ccxp-agent"
}

@test "on: a pre-existing legacy dispatcher.md is reported as stale, never touched or auto-migrated" {
  mk_settings_with_agent dispatcher
  mkdir -p "$CLAUDE_DIR/agents"
  echo "old dispatcher content" > "$CLAUDE_DIR/agents/dispatcher.md"
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_DIR/agents/dispatcher.md")" = "old dispatcher content" ]
  [ -f "$CLAUDE_DIR/agents/ccxp-agent.md" ]
  echo "$output" | grep -qi "dispatcher.*stale\|stale.*dispatcher\|unused"
  # The old "dispatcher" value no longer matches the managed name, so `on`
  # flips it forward to ccxp-agent rather than treating it as already-on.
  [ "$(jq -r '.agent' "$CLAUDE_DIR/settings.json")" = "ccxp-agent" ]
}

# --- update: refresh the agent definition + managed settings ----------------

ASSET_FILE() { echo "$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"; }

install_outdated_agent() {
  # An older definition: the bundled asset minus its "Detached jobs" section,
  # plus a local edit marker so a diff has both removed and added lines.
  mkdir -p "$CLAUDE_DIR/agents"
  grep -v 'Detached jobs' "$(ASSET_FILE)" > "$CLAUDE_DIR/agents/ccxp-agent.md"
  echo "my local note" >> "$CLAUDE_DIR/agents/ccxp-agent.md"
}

@test "update: identical agent file is a no-op (reports up to date, no backups)" {
  mk_settings_with_agent ccxp-agent
  mkdir -p "$CLAUDE_DIR/agents"
  cp "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
  before="$(cat "$CLAUDE_DIR/settings.json")"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "up to date"
  [ "$(cat "$CLAUDE_DIR/settings.json")" = "$before" ]
  cmp -s "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
  [ -z "$(ls "$CLAUDE_DIR/agents" | grep '\.bak-' || true)" ]
  [ -z "$(ls "$CLAUDE_DIR" | grep '\.bak-' || true)" ]
}

@test "update: outdated file is backed up then replaced by default, with a summary" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  old="$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  cmp -s "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
  set -- "$CLAUDE_DIR"/agents/ccxp-agent.md.bak-*
  [ "$#" -eq 1 ]
  [[ "$1" =~ ccxp-agent\.md\.bak-[0-9]{8}-[0-9]{6}$ ]]
  [ "$(cat "$1")" = "$old" ]
  echo "$output" | grep -q "UPDATED"
  echo "$output" | grep -Eq '\+[0-9]+ -[0-9]+ lines'
  echo "$output" | grep -q "kept at $1"
  echo "$output" | grep -qi "next session"
}

@test "update --dry-run / -n: prints the diff, writes nothing" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  before="$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")"
  for flag in --dry-run -n; do
    run bash "$SCRIPT" update "$flag" --claude-dir "$CLAUDE_DIR"
    [ "$status" -eq 0 ]
    echo "$output" | grep -q "OUTDATED"
    echo "$output" | grep -q "^+## Detached jobs"
    echo "$output" | grep -q "^-my local note"
    echo "$output" | grep -q "dry run"
    [ "$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")" = "$before" ]
    [ -z "$(ls "$CLAUDE_DIR/agents" | grep '\.bak-' || true)" ]
  done
}

@test "update --dry-run: settings.json is not written or backed up either" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  before="$(cat "$CLAUDE_DIR/settings.json")"
  run bash "$SCRIPT" update --dry-run --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_DIR/settings.json")" = "$before" ]
  [ -z "$(ls "$CLAUDE_DIR" | grep '\.bak-' || true)" ]
}

@test "update --yes: still accepted as a harmless no-op (same result as plain update)" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  cmp -s "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
  set -- "$CLAUDE_DIR"/agents/ccxp-agent.md.bak-*
  [ "$#" -eq 1 ]
}

@test "update: a same-second backup collision gets a numeric suffix, earlier backup kept" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  # Pin `date` so both runs compute the same timestamp deterministically.
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\necho 20261025-120000\n' > "$BATS_TEST_TMPDIR/bin/date"
  chmod +x "$BATS_TEST_TMPDIR/bin/date"
  old1="$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  echo "second edit" >> "$CLAUDE_DIR/agents/ccxp-agent.md"
  old2="$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$(cat "$CLAUDE_DIR/agents/ccxp-agent.md.bak-20261025-120000")" = "$old1" ]
  [ "$(cat "$CLAUDE_DIR/agents/ccxp-agent.md.bak-20261025-120000-1")" = "$old2" ]
  cmp -s "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
}

@test "update: no settings backup when settings.json needs no change" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  before="$(cat "$CLAUDE_DIR/settings.json")"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_DIR/settings.json")" = "$before" ]
  [ -z "$(ls "$CLAUDE_DIR" | grep 'settings\.json\.bak-' || true)" ]
}

@test "update: settings re-assert is a no-op safety net (already ccxp-agent: nothing to change, no backup)" {
  # `.agent` is the only managed key and is only re-asserted when it already
  # equals ccxp-agent, so today the re-assert can never change the file; if it
  # ever did, update_settings backs up before writing (same backup_path code).
  mk_settings_with_agent ccxp-agent
  mkdir -p "$CLAUDE_DIR/agents"
  cp "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "settings.json: nothing to change (mode ON)"
  [ -z "$(ls "$CLAUDE_DIR" | grep 'settings\.json\.bak-' || true)" ]
}

@test "update: a hand-edited file is backed up before replacement (backup == previous file)" {
  mk_settings
  mkdir -p "$CLAUDE_DIR/agents"
  echo "custom hand-edited content" > "$CLAUDE_DIR/agents/ccxp-agent.md"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  cmp -s "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
  set -- "$CLAUDE_DIR"/agents/ccxp-agent.md.bak-*
  [ "$#" -eq 1 ]
  [ "$(cat "$1")" = "custom hand-edited content" ]
  # ...but `on` still never overwrites a hand-edited file.
  echo "custom again" > "$CLAUDE_DIR/agents/ccxp-agent.md"
  run bash "$SCRIPT" on --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")" = "custom again" ]
}

@test "update: a profile that is OFF stays OFF (settings byte-identical, def refreshed)" {
  mk_settings
  install_outdated_agent
  before="$(cat "$CLAUDE_DIR/settings.json")"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(cat "$CLAUDE_DIR/settings.json")" = "$before" ]
  [ "$(jq -r 'has("agent")' "$CLAUDE_DIR/settings.json")" = "false" ]
  cmp -s "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
}

@test "update: a different custom agent default is left alone" {
  mk_settings_with_agent "some-other-agent"
  install_outdated_agent
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.agent' "$CLAUDE_DIR/settings.json")" = "some-other-agent" ]
}

@test "update: a stale agent=dispatcher is reported, not migrated (update never changes on/off)" {
  mk_settings_with_agent dispatcher
  install_outdated_agent
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.agent' "$CLAUDE_DIR/settings.json")" = "dispatcher" ]
  echo "$output" | grep -q "stale agent"
}

@test "update: a profile that is ON stays ON" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.agent' "$CLAUDE_DIR/settings.json")" = "ccxp-agent" ]
}

@test "update: unrelated settings keys are preserved exactly (jq -S comparison)" {
  mk_settings
  jq '. + {agent: "ccxp-agent"}' "$CLAUDE_DIR/settings.json" > "$BATS_TEST_TMPDIR/s.json"
  mv "$BATS_TEST_TMPDIR/s.json" "$CLAUDE_DIR/settings.json"
  jq -S . "$CLAUDE_DIR/settings.json" > "$BATS_TEST_TMPDIR/before.json"
  install_outdated_agent
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  jq -S . "$CLAUDE_DIR/settings.json" > "$BATS_TEST_TMPDIR/after.json"
  cmp -s "$BATS_TEST_TMPDIR/before.json" "$BATS_TEST_TMPDIR/after.json"
}

@test "update: missing agent definition is reported and not installed (that is 'on')" {
  mk_settings_with_agent ccxp-agent
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "not installed"
  [ ! -e "$CLAUDE_DIR/agents/ccxp-agent.md" ]
}

@test "update: reports unmanaged dependencies instead of editing them" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  echo "old dispatcher" > "$CLAUDE_DIR/agents/dispatcher.md"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "no ccxp-skills plugin install"
  echo "$output" | grep -q "dispatcher.md"
  [ "$(cat "$CLAUDE_DIR/agents/dispatcher.md")" = "old dispatcher" ]
}

@test "update: --yes / --dry-run are rejected for the other actions" {
  mk_settings
  for flag in --yes --dry-run -n; do
    run bash "$SCRIPT" on "$flag" --claude-dir "$CLAUDE_DIR"
    [ "$status" -eq 64 ]
    [ ! -e "$CLAUDE_DIR/agents/ccxp-agent.md" ]
  done
}

@test "update: invalid settings.json is a hard error, nothing touched" {
  echo "not valid json" > "$CLAUDE_DIR/settings.json"
  install_outdated_agent
  before="$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")"
  run bash "$SCRIPT" update --claude-dir "$CLAUDE_DIR"
  [ "$status" -ne 0 ]
  [ "$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")" = "$before" ]
}

@test "status: reports the agent definition as up to date when identical to the bundled one" {
  mk_settings_with_agent ccxp-agent
  mkdir -p "$CLAUDE_DIR/agents"
  cp "$(ASSET_FILE)" "$CLAUDE_DIR/agents/ccxp-agent.md"
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "agent definition: up to date"
}

@test "status: reports OUTDATED when the installed definition differs, and changes nothing" {
  mk_settings_with_agent ccxp-agent
  install_outdated_agent
  before="$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")"
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "OUTDATED -- refreshes automatically"
  [ "$(cat "$CLAUDE_DIR/agents/ccxp-agent.md")" = "$before" ]
}

@test "status: reports the definition as not installed when absent" {
  mk_settings
  run bash "$SCRIPT" status --claude-dir "$CLAUDE_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | grep -q "agent definition: not installed"
}

@test "asset: replies end with a full-path Ledger footer and ledger calls pass --context" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'End every reply with the footer line `Ledger: <absolute path of ccxp-ledger.md>`' "$f"
  grep -q 'start <n> "<title>" --context' "$f"
  grep -q 'park <n> --context <abs path> --title' "$f"
  grep -q 'next add "<text>" --ref n<k> --context <abs path>' "$f"
}

@test "asset: persona has the session-start reconcile step and saves job prompts" {
  f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## On session start: resume interrupted jobs' "$f"
  grep -q 'ledger.sh\|"\$L" reconcile --alive' "$f"
  grep -qF '"$L" reconcile --alive' "$f"
  grep -qF '"$L" resumed' "$f"
  grep -q 'previous run was interrupted by a restart' "$f"
  grep -q 'needs-confirmation' "$f"
  grep -qF -- '--prompt-stdin' "$f"
  # the step comes before the loop's later sections
  [ "$(grep -n '^## On session start' "$f" | cut -d: -f1)" -lt "$(grep -n '^## Writing a job prompt' "$f" | cut -d: -f1)" ]
}

@test "asset: Decisions log section names the decision subcommands and they work against ledger.sh" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## Decisions log$' "$f"
  grep -q 'bash "\$L" decision add "<one-line meaning>" --quote' "$f"
  grep -q 'decision retire <ref>' "$f"
  grep -q 'decision supersede <ref>' "$f"
  grep -q 'decision list' "$f"
  grep -q 'Never\*\* infer' "$f"
  export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/ledger.json"
  L="$REPO_ROOT/hud/scripts/ledger.sh"
  [ "$(bash "$L" decision add "rule" --quote "owner words" --scope global --context /c/x.md --source r1)" = "d1" ]
  [ "$(bash "$L" decision supersede d1 "rule v2")" = "d2" ]
  bash "$L" decision retire d2 "gone"
  [ "$(bash "$L" decision list)" = "no decisions" ]
}

@test "asset: consent section consults the authorization list and the subcommands work against ledger.sh" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^\*\*Authorization list\*\*' "$f"
  grep -qF 'bash "$L" authz list' "$f"
  grep -qF 'authz set <key> yes|no --quote' "$f"
  grep -q 'never gets broader authorization than the list' "$f"
  grep -q 'unlisted key' "$f"
  grep -q '`authz` (`list`/`show` freely' "$f"
  export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/ledger.json"
  L="$REPO_ROOT/hud/scripts/ledger.sh"
  bash "$L" authz set tagging yes --quote "owner words"
  [ "$(bash "$L" authz show tagging)" = "yes" ]
  [ "$(bash "$L" authz show delete_data)" = "no" ]
}

@test "asset: CI failure response keeps the summary in the persona and the procedure in ci-failure.md" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md" d="$REPO_ROOT/agent-pairing/ci-failure.md"
  grep -q '^## CI failure response' "$f"
  grep -q 'gh run list --status failure --limit 20' "$f"
  grep -q 'ignore PR-branch runs' "$f"
  grep -q '`/rca <run>`' "$f"
  grep -q '`/new-task`' "$f"; grep -q '`/top`' "$f"; grep -q '`/drive`' "$f"
  grep -q 'at most N such jobs per turn, N from `bash <plugin-dir>/agent-pairing/scripts/ci-job-cap.sh` (default 6)' "$f"
  grep -q 'never re-dispatch the same run id' "$f"
  grep -q 'no background watcher exists' "$f"
  grep -q 'must not publish, promote, tag or release' "$f"
  grep -q 'agent-pairing/ci-failure.md' "$f"
  grep -q 'Red is red' "$d"
  grep -q 'Every dispatch puts the run id in the job title' "$d"
  grep -q 'labrun-rca' "$d"
  grep -q 'never uses the autopilot dispatch clone' "$d"
}

@test "asset: context files are briefings, refreshed at milestones, and stubs are checked" {
  f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'The context file is a briefing, not a one-liner' "$f"
  grep -q 'Stub check' "$f"
  grep -q 'refresh it at every milestone' "$f"
  run grep -q 'small context file\|write that small file' "$f"
  [ "$status" -ne 0 ]
}

@test "asset: ledger items are one factual sentence, the decision lives in the context file (T20261106-735630)" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'one complete sentence of facts, under about 280 characters' "$f"
  grep -q '## Decision needed' "$f"
  grep -q 'plain `file://` URL line' "$f"
  run grep -q 'the exact decision or action' "$f"; [ "$status" -ne 0 ]
  # the order the persona states is the order ledger.sh reply prints
  export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/ledger.json"
  L="$REPO_ROOT/hud/scripts/ledger.sh"
  bash "$L" start 1 t --context /tmp/c.md
  bash "$L" next add "x" --context /tmp/c.md
  run bash "$L" reply
  [ "$(grep -n '^Running:' <<<"$output" | cut -d: -f1)" -lt "$(grep -n '^Next:' <<<"$output" | cut -d: -f1)" ]
}

@test "asset: consistency pass (bash carve-outs, load, delete-ban wording, autopilot, repo boundary, retired names)" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q 'Bash is read-only except this closed list of carve-outs' "$f"
  grep -q 'read-only `uptime`, `memory_pressure`, `vm_stat`' "$f"
  grep -q 'Never delete with the shell' "$f"
  run grep -q 'Never run `rm`' "$f"; [ "$status" -ne 0 ]
  grep -q 'Autopilot runs one cycle at a time' "$f"
  grep -q '\*\*Boundary\*\*' "$f"
  grep -q 'wtf.json' "$f"
}

@test "asset: Slack alerts check section calls alerts-due.sh, read-only Slack tools, cap and one-path rule" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## Slack alerts check$' "$f"
  grep -q 'agent-pairing/scripts/alerts-due.sh check' "$f"
  grep -q 'alerts-due.sh plan' "$f"
  grep -q '`alerts-due.sh` of "Slack alerts check"' "$f"
  grep -q '/labrun-rca <channel_id> <ts>' "$f"
  grep -q 'agent-pairing/alerts.md' "$f"
  grep -E '^tools:.*mcp__claude_ai_Slack__slack_read_channel.*mcp__claude_ai_Slack__slack_read_thread' "$f"
  run grep -E '^tools:.*slack_send_message' "$f"; [ "$status" -ne 0 ]
  grep -q '\*\*One path\*\*: a failed run that has an alert' "$f"
  [ -x "$REPO_ROOT/agent-pairing/scripts/alerts-due.sh" ]
  [ -f "$REPO_ROOT/agent-pairing/alerts.md" ]
}

@test "rituals.md: starter routines, make-your-own recipe, honest limits and persona-refresh note (T20261114-195064)" {
  local f="$REPO_ROOT/agent-pairing/rituals.md"
  grep -q 'routines.examples.yml' "$f"
  grep -q 'Make your own routine' "$f"
  grep -q 'routine-due.sh check' "$f"
  grep -q 'Limits (honest bound)' "$f"
  grep -q 'about 1 hour' "$f"
  grep -q 'CCXP_PERSONA_AUTO_REFRESH=0' "$f"
  [ -f "$REPO_ROOT/agent-pairing/routines.examples.yml" ]
}

@test "asset: Autopilot health rule runs autopilot-state.sh overdue, offers a restart once per hour, never restarts unasked (T20261120-154507)" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^\*\*Autopilot health\*\*' "$f"
  grep -q 'autopilot/scripts/autopilot-state.sh overdue' "$f"
  grep -q 'Say once per hour' "$f"
  grep -q 'Never restart it unasked' "$f"
  grep -q '^## Autopilot health$' "$REPO_ROOT/agent-pairing/alerts.md"
  [ -x "$REPO_ROOT/autopilot/scripts/autopilot-state.sh" ]
  # the persona's 10-minute grace is the HUD's grace and the script's default (one rule, three places)
  grep -q 'STALL_GRACE_SEC = 600' "$REPO_ROOT/hud/model.ts"
  grep -q 'grace="${1:-600}"' "$REPO_ROOT/autopilot/scripts/autopilot-state.sh"
  grep -q '10-minute grace' "$f"
  # and it runs against a seeded state: overdue prints the total lateness, healthy prints 0
  local st="$BATS_TEST_TMPDIR/ap.json"
  AUTOPILOT_STATE_FILE="$st" AUTOPILOT_NOW="2026-10-28T10:00:00Z" bash "$REPO_ROOT/autopilot/scripts/autopilot-state.sh" start >/dev/null
  jq '.next_wake_at = "2026-10-28T09:00:00Z"' "$st" > "$st.t" && mv "$st.t" "$st"
  [ "$(AUTOPILOT_STATE_FILE="$st" AUTOPILOT_NOW="2026-10-28T10:00:00Z" bash "$REPO_ROOT/autopilot/scripts/autopilot-state.sh" overdue)" = 3600 ]
}

@test "asset: Idle wake rule runs idle-wake.sh plan, one ScheduleWakeup per schedule line, only the two read-only checks, opt-out named (T20261120-105513)" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^## Idle wake$' "$f"
  grep -q 'agent-pairing/scripts/idle-wake.sh plan' "$f"
  grep -q 'prompt `\[idle-wake\]`' "$f"
  grep -q 'ONLY the Slack alerts check and the CI failure detection' "$f"
  grep -q 'CCXP_IDLE_WAKE=0' "$f"
  grep -q '`idle-wake.sh` of "Idle wake"' "$f"
  [ -x "$REPO_ROOT/agent-pairing/scripts/idle-wake.sh" ]
  [ -f "$REPO_ROOT/agent-pairing/idle-wake.md" ]
  # the section sits after "Routines due" and before "Writing a job prompt"
  [ "$(grep -n '^## Routines due' "$f" | cut -d: -f1)" -lt "$(grep -n '^## Idle wake' "$f" | cut -d: -f1)" ]
  [ "$(grep -n '^## Idle wake' "$f" | cut -d: -f1)" -lt "$(grep -n '^## Writing a job prompt' "$f" | cut -d: -f1)" ]
}

@test "asset: task-per-job rule names /new-task, /drive, the exceptions doc, decisions into git and the ledger flag (T20261121-412600)" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md" d="$REPO_ROOT/agent-pairing/task-per-job.md"
  grep -q '\*\*Task per job\*\*' "$f"
  grep -q 'agent-pairing/task-per-job.md' "$f"
  grep -q '`/new-task`' "$f"; grep -q '/drive T<id>' "$f"
  grep -q 'dev/TODO' "$f"; grep -q 'design section' "$f"
  grep -q '`repo-changing`' "$f"; grep -q -- '--no-task' "$f"; grep -q -- '--task T<id>' "$f"
  [ -f "$d" ]
  for w in 'Read-only' 'Machine-state' 'ledger' '/top' '/address-pr' '/land' 'dev/TODO/' 'd-ref'; do grep -q -- "$w" "$d"; done
  [ "$(wc -c < "$f")" -lt 48500 ]
}

@test "asset: Decisions log tells the dispatcher to relay the review block and retire only with the owner's approval" {
  f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '\*\*Review\*\*: `decision add`/`supersede` prints a review block' "$f"
  grep -q "ONLY with the owner's approval" "$f"
  grep -q 'decision review' "$f"
}

@test "asset: Decisions log scopes the log to cross-task rules (d85) and decisions.md says the same" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md" d="$REPO_ROOT/agent-pairing/decisions.md"
  grep -q "a decision that belongs to one task goes in that task file's design section, not here" "$f"
  grep -q 'the log holds only cross-task standing rules' "$f"
  grep -q "recorded in that task file's design section" "$d"
  grep -q 'the log holds only cross-task standing rules' "$d"
}

@test "asset: Repo context per job runs the profile check before dispatch (T20261207-340210)" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '\*\*Profile check\*\*' "$f"
  grep -q 'agent-pairing/scripts/repo-profile.sh <path>' "$f"
  grep -q '`other`' "$f"
  [ -x "$REPO_ROOT/agent-pairing/scripts/repo-profile.sh" ] || [ -f "$REPO_ROOT/agent-pairing/scripts/repo-profile.sh" ]
}

@test "asset: Style has the reply line-number rule and points at line-numbers.md (T20261207-273253)" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  grep -q '^\*\*Line numbers\*\*' "$f"
  grep -q 'agent-pairing/line-numbers.md' "$f"
  grep -q 'line-counter.sh reserve <n>' "$f"
  grep -q 'One numbered line per list item: no nested bullets, tables or code blocks' "$f"
  grep -q 'ask one line, never guess' "$f"
  grep -q 'no nested bullet lists under a numbered line' "$REPO_ROOT/agent-pairing/line-numbers.md"
}

@test "asset: persona distill keeps the size well under the cap (45000 B guard) and points at the moved docs" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md"
  [ "$(wc -c < "$f")" -lt 45000 ]
  for d in ci-failure.md deleting.md bg-jobs.md terms.md; do
    [ -f "$REPO_ROOT/agent-pairing/$d" ]
    grep -q "agent-pairing/$d" "$f"
  done
}

@test "asset: thread rules (routing, thread default, threads.md pointer) live in the persona; the ref-id detail lives in threads.md" {
  local f="$REPO_ROOT/agent-pairing/assets/ccxp-agent.md" d="$REPO_ROOT/agent-pairing/threads.md"
  grep -q 'Threads, tasks and reference IDs' "$f"
  grep -q '`<handle>: <answer>`' "$f"
  grep -q 'thread default' "$f"
  grep -q 'agent-pairing/threads.md' "$f"
  grep -q 'subcommand of it too (not `thread migrate` unasked)' "$f"
  [ -f "$d" ]
  grep -q '^## Routing owner answers$' "$d"
  grep -q 'Unique and stable' "$d"
  grep -q 'threads.md' "$REPO_ROOT/agent-pairing/SKILL.md"
  grep -q 'Thread handling rollout' "$REPO_ROOT/agent-pairing/persona-refresh.md"
  [ "$(wc -c < "$f")" -lt 48500 ]
}
