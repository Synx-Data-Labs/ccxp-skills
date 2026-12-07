#!/usr/bin/env bats
# Tests for hud/scripts/ledger.sh (HUD jobs ledger).

bats_require_minimum_version 1.5.0
load test_helper
LEDGER="$REPO_ROOT/hud/scripts/ledger.sh"

setup() { export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/sub/ledger.json"; }

@test "start/finish track running jobs; lifetime is the highest number ever started" {
  bash "$LEDGER" start 229 "first"
  bash "$LEDGER" start 230 "second"
  bash "$LEDGER" finish 229
  run bash "$LEDGER" show
  [ "$(jq -c '.running | map({job, title, context})' <<<"$output")" = '[{"job":230,"title":"second","context":""}]' ]
  [ "$(jq .lifetime_jobs <<<"$output")" = "230" ]
  [ "$(jq .next_job <<<"$output")" = "231" ]
  bash "$LEDGER" start 12 "older number"
  [ "$(bash "$LEDGER" show | jq .lifetime_jobs)" = "230" ]
}

@test "park/unpark are idempotent; parked is one array, set-parked is a no-op" {
  bash "$LEDGER" park k5; bash "$LEDGER" park 5; bash "$LEDGER" park k6
  [ "$(bash "$LEDGER" show | jq '.parked | length')" = "2" ]
  bash "$LEDGER" unpark k6; bash "$LEDGER" unpark k6
  run bash "$LEDGER" show
  [ "$(jq -c .parked <<<"$output")" = '[{"id":"k5","context":""}]' ]
  [ "$(jq 'has("parked_ids")' <<<"$output")" = "false" ]
  run bash "$LEDGER" set-parked 7
  [ "$status" -eq 0 ]
  [ "$(bash "$LEDGER" show | jq '.parked | length')" = "1" ]
}

@test "--context is stored for start, park and next add; a later start keeps it; park updates in place" {
  bash "$LEDGER" start 8 "job" --context /ctx/a.md
  bash "$LEDGER" start 8 "job again"
  [ "$(bash "$LEDGER" next add "q" --context /ctx/n.md)" = "n1" ]
  [ "$(bash "$LEDGER" next add "plain")" = "n2" ]
  bash "$LEDGER" park k3 --context /ctx/p.md --title "Parked thing"
  bash "$LEDGER" park k3 --context /ctx/p2.md
  run bash "$LEDGER" show
  [ "$(jq -c '.running | map({job, title, context})' <<<"$output")" = '[{"job":8,"title":"job again","context":"/ctx/a.md"}]' ]
  [ "$(jq -c '[.next[] | [.ref, .context]]' <<<"$output")" = '[["n1","/ctx/n.md"],["n2",""]]' ]
  [ "$(jq -c .parked <<<"$output")" = '[{"id":"k3","context":"/ctx/p2.md","title":"Parked thing"}]' ]
  run bash "$LEDGER" next add "x" --context relative/path
  [ "$status" -ne 0 ]
  run bash "$LEDGER" park k4 --context
  [ "$status" -ne 0 ]
}

@test "every write renders ccxp-ledger.md with clickable context paths on their own lines" {
  bash "$LEDGER" start 8 "job" --context /ctx/a.md
  bash "$LEDGER" next add "q" --context /ctx/n.md
  bash "$LEDGER" park k3 --context /ctx/p.md --title "Parked thing"
  md="$(dirname "$CCXP_LEDGER_FILE")/ledger.md"
  [ -f "$md" ]
  grep -q '^## Running (1)$' "$md"
  grep -Eq '^- r8 \[[0-9]{2}:[0-9]{2}\] job$' "$md"
  grep -q '^  file:///ctx/a.md$' "$md"
  grep -q '^- n1 q$' "$md"
  grep -q '^  file:///ctx/n.md$' "$md"
  grep -q '^- k3 Parked thing$' "$md"
  grep -q '^  file:///ctx/p.md$' "$md"
  bash "$LEDGER" finish 8
  grep -q '^## Running (0)$' "$md"
}

@test "old file migrates on first write: backup kept, parked_ids become items, count discrepancy reported" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"lifetime_jobs":9,"parked":3,"parked_ids":["k5"],"running":[{"job":9,"title":"t"}]}' > "$CCXP_LEDGER_FILE"
  old=$(cat "$CCXP_LEDGER_FILE")
  run --separate-stderr bash "$LEDGER" next add "q"
  [[ "$stderr" == *"legacy parked count 3 > 1 ids"* ]]
  [ "$(jq -c .parked "$CCXP_LEDGER_FILE")" = '[{"id":"k5","context":""}]' ]
  [ "$(jq .schema "$CCXP_LEDGER_FILE")" = "4" ]
  bak=$(ls "$CCXP_LEDGER_FILE".bak-*)
  [ "$(cat "$bak")" = "$old" ]
  bash "$LEDGER" next add "again"
  [ "$(ls "$CCXP_LEDGER_FILE".bak-* | wc -l | tr -d ' ')" = "1" ]
}

@test "missing file shows {}; corrupt file starts fresh; bad args fail without writing" {
  run bash "$LEDGER" show
  [ "$output" = "{}" ]
  run bash "$LEDGER" start abc "x"
  [ "$status" -ne 0 ]
  [ ! -e "$CCXP_LEDGER_FILE" ]
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"; echo '{{bad' > "$CCXP_LEDGER_FILE"
  bash "$LEDGER" start 3 "t"
  [ "$(bash "$LEDGER" show | jq .lifetime_jobs)" = "3" ]
  # no stray temp files left behind: json, md, the start log and the backup of the corrupt file
  [ "$(ls "$(dirname "$CCXP_LEDGER_FILE")" | wc -l | tr -d ' ')" = "4" ]
}


@test "next add/done allocate increasing n refs and never reuse one" {
  run bash "$LEDGER" next add "Nightly fix: which repo?" --context /c/n1-q.md
  [ "$output" = "n1" ]
  [ "$(bash "$LEDGER" next add "second")" = "n2" ]
  bash "$LEDGER" next done n1
  bash "$LEDGER" next done 1
  run bash "$LEDGER" show
  [ "$(jq -c '[.next[].ref]' <<<"$output")" = '["n2"]' ]
  [ "$(jq '.next | length' <<<"$output")" = "1" ]
  [ "$(jq .ref_counters.n <<<"$output")" = "2" ]
  [ "$(bash "$LEDGER" next add "third")" = "n3" ]
  [ "$(bash "$LEDGER" show | jq -r '.next[0].added_at | length')" = "20" ]
  run bash "$LEDGER" next done n99
  [ "$status" -eq 0 ]
}

@test "input/action are deprecated aliases writing into the same next list" {
  [ "$(bash "$LEDGER" action add "merge PR 5")" = "n1" ]
  [ "$(bash "$LEDGER" input add "q")" = "n2" ]
  bash "$LEDGER" action done N1
  run bash "$LEDGER" show
  [ "$(jq '.next | length' <<<"$output")" = "1" ]
  [ "$(jq -c '[.next[].ref]' <<<"$output")" = '["n2"]' ]
  [ "$(jq 'has("inputs") or has("actions")' <<<"$output")" = "false" ]
  bash "$LEDGER" input done 2
  [ "$(bash "$LEDGER" show | jq '.next | length')" = "0" ]
}

@test "old-shape inputs/actions migrate into next on first write, legacy refs kept" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"lifetime_jobs":5,"parked":0,"parked_ids":[],"running":[],"inputs":[{"ref":"i3","text":"q","added_at":"x"}],"actions":[{"ref":"a2","text":"do","added_at":"y"}],"ref_counters":{"i":3,"a":2,"s":4,"k":1}}' > "$CCXP_LEDGER_FILE"
  run bash "$LEDGER" show
  [ "$(jq '.next | length' <<<"$output")" = "2" ]
  [ "$(jq -c '[.next[].ref]' <<<"$output")" = '["i3","a2"]' ]
  [ "$(bash "$LEDGER" next add "new")" = "n1" ]
  [ "$(jq 'has("inputs") or has("actions")' "$CCXP_LEDGER_FILE")" = "false" ]
  [ "$(jq -c '[.next[].ref]' "$CCXP_LEDGER_FILE")" = '["i3","a2","n1"]' ]
  [ "$(jq -c .ref_counters "$CCXP_LEDGER_FILE")" = '{"n":1,"s":4,"k":1}' ]
  bash "$LEDGER" next done i3
  bash "$LEDGER" next done a2
  [ "$(jq -c '[.next[].ref]' "$CCXP_LEDGER_FILE")" = '["n1"]' ]
}

@test "ref next allocates n, s and k; ref bump n22 syncs the counter" {
  bash "$LEDGER" ref bump n22
  [ "$(bash "$LEDGER" ref next n)" = "n23" ]
  [ "$(bash "$LEDGER" next add "q")" = "n24" ]
  bash "$LEDGER" ref bump n3
  [ "$(bash "$LEDGER" show | jq .ref_counters.n)" = "24" ]
}

@test "ref next allocates s and k; ref bump only raises; park bumps k" {
  [ "$(bash "$LEDGER" ref next s)" = "s1" ]
  [ "$(bash "$LEDGER" ref next s)" = "s2" ]
  bash "$LEDGER" ref bump s10
  [ "$(bash "$LEDGER" ref next s)" = "s11" ]
  bash "$LEDGER" ref bump s3
  [ "$(bash "$LEDGER" show | jq .ref_counters.s)" = "11" ]
  bash "$LEDGER" park k20
  [ "$(bash "$LEDGER" ref next k)" = "k21" ]
  bash "$LEDGER" unpark k20
  [ "$(bash "$LEDGER" show | jq .ref_counters.k)" = "21" ]
}

@test "long text is truncated to 300 chars and control chars are stripped" {
  long=$(printf 'x%.0s' $(seq 1 400))
  bash "$LEDGER" next add "$long"
  bash "$LEDGER" next add "$(printf 'a\nb\tc')"
  run bash "$LEDGER" show
  [ "$(jq '.next[0].text | length' <<<"$output")" = "300" ]
  [ "$(jq -r '.next[1].text' <<<"$output")" = "abc" ]
}

@test "bad new-subcommand args fail without touching the file" {
  bash "$LEDGER" start 1 "t"
  before=$(cat "$CCXP_LEDGER_FILE")
  for args in "next add" "next add ''" "next done x" "next nope" "input add" "action done" "ref next r" "ref next i" "ref next a" "park k1 --context rel" "start 1 t --context" "ref next" "ref bump x5" "ref bump n" "ref nope"; do
    run bash -c "bash '$LEDGER' $args"
    [ "$status" -ne 0 ]
  done
  [ "$(cat "$CCXP_LEDGER_FILE")" = "$before" ]
  [ "$(ls "$(dirname "$CCXP_LEDGER_FILE")" | wc -l | tr -d ' ')" = "3" ]   # json, md, start log
}

@test "old-shape file keeps working and gains the new fields on first write" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"lifetime_jobs":346,"parked":3,"parked_ids":["k5","k7","k8"],"running":[],"updated_at":"x","next_job":347}' > "$CCXP_LEDGER_FILE"
  run bash "$LEDGER" show
  [ "$(jq .lifetime_jobs <<<"$output")" = "346" ]
  [ "$(jq '.next | length' <<<"$output")" = "0" ]
  [ "$(jq 'has("inputs") or has("actions")' <<<"$output")" = "false" ]
  [ "$(jq -c .ref_counters <<<"$output")" = '{"n":0,"s":0,"k":0}' ]
  bash "$LEDGER" start 347 "t"
  [ "$(bash "$LEDGER" next add "q")" = "n1" ]
  run bash "$LEDGER" show
  [ "$(jq -c '[.parked[].id]' <<<"$output")" = '["k5","k7","k8"]' ]
  [ "$(jq .next_job <<<"$output")" = "348" ]
}

@test "show --brief prints one summary line" {
  bash "$LEDGER" start 1 "t"; bash "$LEDGER" park 2; bash "$LEDGER" next add "q"
  run bash "$LEDGER" show --brief
  [ "$output" = "running=1 parked=1 next=1" ]
}

@test "huge ref numbers are rejected and do not poison the counter" {
  run bash "$LEDGER" ref bump n99999999999999999999
  [ "$status" -ne 0 ]
  run bash "$LEDGER" park k99999999999999999999
  [ "$status" -ne 0 ]
  [ "$(bash "$LEDGER" ref next n)" = "n1" ]
}

@test "text is truncated by characters, not bytes" {
  bash "$LEDGER" next add "$(printf 'é%.0s' $(seq 1 400))"
  [ "$(bash "$LEDGER" show | jq '.next[0].text | length')" = "300" ]
}

@test "start stores HH:MM started_at and a re-start keeps it" {
  bash "$LEDGER" start 8 "job"
  at=$(bash "$LEDGER" show | jq -r '.running[0].started_at')
  [[ "$at" =~ ^[0-9]{2}:[0-9]{2}$ ]]
  bash "$LEDGER" start 8 "job again"
  [ "$(bash "$LEDGER" show | jq -r '.running[0].started_at')" = "$at" ]
}

@test "next add --ref picks a ref, bumps the counter, rejects a taken ref" {
  [ "$(bash "$LEDGER" next add "a" --ref n75)" = "n75" ]
  [ "$(bash "$LEDGER" show | jq .ref_counters.n)" = "75" ]
  [ "$(bash "$LEDGER" next add "b")" = "n76" ]
  run bash "$LEDGER" next add "dup" --ref n75
  [ "$status" -ne 0 ]
  [ "$(bash "$LEDGER" show | jq '.next | length')" = "2" ]
  [ "$(bash "$LEDGER" next add "low" --ref n3)" = "n3" ]
  [ "$(bash "$LEDGER" show | jq .ref_counters.n)" = "76" ]
  run bash "$LEDGER" next add "bad" --ref x3
  [ "$status" -ne 0 ]
}

@test "next add warns (stderr only, exit 0) when the context file name does not start with the ref" {
  run --separate-stderr bash "$LEDGER" next add "a" --context /ctx/notes.md
  [ "$status" -eq 0 ]
  [ "$output" = "n1" ]
  [[ "$stderr" == *"notes.md should start with n1-"* ]]
  run --separate-stderr bash "$LEDGER" next add "b" --ref n9 --context /ctx/n8-other.md
  [ "$status" -eq 0 ]
  [ "$output" = "n9" ]
  [[ "$stderr" == *"should start with n9-"* ]]
  [ "$(bash "$LEDGER" show | jq '.next | length')" = "2" ]
}

@test "next add is silent about naming when the context file starts with the ref (reserved or auto)" {
  ref=$(bash "$LEDGER" ref next n)
  [ "$ref" = "n1" ]
  run --separate-stderr bash "$LEDGER" next add "a" --ref "$ref" --context /ctx/n1-slug-T20261109-338243.md
  [ "$status" -eq 0 ]
  [ "$output" = "n1" ]
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" next add "b" --context /ctx/n2-slug.md
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" next add "c" --context /ctx/n30x.md
  [[ "$stderr" == *"should start with n3-"* ]]
}

@test "next add accepts n<k>-r<job>-t<taskid>-<slug> and its absent-part forms silently, also via ref next n then --ref" {
  ref=$(bash "$LEDGER" ref next n)
  [ "$ref" = "n1" ]
  run --separate-stderr bash "$LEDGER" next add "a" --ref "$ref" --context /ctx/n1-r1222-t20261109-338243-release.md
  [ "$status" -eq 0 ]
  [ "$output" = "n1" ]
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" next add "b" --context /ctx/n2-r1222-slug.md
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" next add "c" --context /ctx/n3-t20261109-338243-slug.md
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" next add "d" --context /ctx/n4-slug.md
  [ -z "$stderr" ]
}

@test "next add accepts every legacy context name silently (n-j-slug-t, n-slug-T)" {
  run --separate-stderr bash "$LEDGER" next add "a" --context /ctx/n1-j1222-release-t20261109-338243.md
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" next add "b" --context /ctx/n2-j1222-slug.md
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" next add "c" --context /ctx/n3-slug-T20261109-338243.md
  [ -z "$stderr" ]
}

@test "next add warning names the n<k>-r<job>-t<taskid>-<slug> pattern and the legacy forms" {
  run --separate-stderr bash "$LEDGER" next add "a" --context /ctx/notes.md
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"should start with n1-"* ]]
  [[ "$stderr" == *"n<k>-r<job>-t<taskid>-<slug>.md"* ]]
  [[ "$stderr" == *"legacy n<k>-j<job>-<slug>[-t<taskid>].md and n<k>-<slug>[-T<taskid>].md"* ]]
}

@test "next add still warns for a job-only name (no n<k>- prefix)" {
  run --separate-stderr bash "$LEDGER" next add "a" --context /ctx/r1222-t20261109-338243-slug.md
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"should start with n1-"* ]]
}

@test "ctxname parses the new grammar and its absent-part forms" {
  run bash "$LEDGER" ctxname /ctx/n305-r1222-t20261109-338243-release-x.md
  [ "$output" = "n=n305 r=r1222 t=t20261109-338243 slug=release-x" ]
  run bash "$LEDGER" ctxname n3-slug.md
  [ "$output" = "n=n3 r= t= slug=slug" ]
  run bash "$LEDGER" ctxname r5-t20261109-107704-a.md
  [ "$output" = "n= r=r5 t=t20261109-107704 slug=a" ]
  run bash "$LEDGER" ctxname n7-t20261109-107704-a.md
  [ "$output" = "n=n7 r= t=t20261109-107704 slug=a" ]
  run bash "$LEDGER" ctxname k4-park.md
  [ "$output" = "n=k4 r= t= slug=park" ]
}

@test "ctxname does not misparse a slug that merely starts with r or t digits" {
  run bash "$LEDGER" ctxname n3-r5-robot-r2-d2.md
  [ "$output" = "n=n3 r=r5 t= slug=robot-r2-d2" ]
  run bash "$LEDGER" ctxname n1-r2d2-x.md
  [ "$output" = "n=n1 r= t= slug=r2d2-x" ]
  run bash "$LEDGER" ctxname r5-t2-notes.md
  [ "$output" = "n= r=r5 t= slug=t2-notes" ]
}

@test "ctxname still reads every legacy name" {
  run bash "$LEDGER" ctxname n305-j1222-release-t20261109-338243.md
  [ "$output" = "n=n305 r=r1222 t=t20261109-338243 slug=release" ]
  run bash "$LEDGER" ctxname n3-slug-T20261109-338243.md
  [ "$output" = "n=n3 r= t=t20261109-338243 slug=slug" ]
  run bash "$LEDGER" ctxname j9-x.md
  [ "$output" = "n= r=r9 t= slug=x" ]
  run bash "$LEDGER" ctxname r9-x.md
  [ "$output" = "n= r=r9 t= slug=x" ]
}

# Regression guard (passes before and after the pattern change): start and park have no name check.
@test "start and park stay silent for job-only r<job>-[t<taskid>-]<slug> and legacy j<job> context names" {
  run --separate-stderr bash "$LEDGER" start 1222 "job" --context /ctx/j1222-slug-t20261109-338243.md
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" park k6 --context /ctx/r1222-t20261109-338243-slug.md
  [ -z "$stderr" ]
  run --separate-stderr bash "$LEDGER" park k5 --context /ctx/j1222-slug.md
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "next done keeps a done history capped at 20 with closed_at" {
  for i in $(seq 1 22); do bash "$LEDGER" next add "t$i" >/dev/null; done
  for i in $(seq 1 22); do bash "$LEDGER" next done n$i; done
  run bash "$LEDGER" show
  [ "$(jq '.done | length' <<<"$output")" = "20" ]
  [ "$(jq -r '.done[0].ref' <<<"$output")" = "n3" ]
  [ "$(jq -r '.done[-1] | [.ref, .text, (.closed_at | length)] | join(",")' <<<"$output")" = "n22,t22,20" ]
  [ "$(jq '.next | length' <<<"$output")" = "0" ]
}

@test "next set edits text and context; unknown ref fails" {
  bash "$LEDGER" next add "old" --context /c/a.md
  bash "$LEDGER" next set n1 --text "new"
  bash "$LEDGER" next set 1 --context /c/b.md
  [ "$(bash "$LEDGER" show | jq -c '.next[0] | [.text, .context, .added_at != ""]')" = '["new","/c/b.md",true]' ]
  run bash "$LEDGER" next set n9 --text x
  [ "$status" -ne 0 ]
  run bash "$LEDGER" next set n1 --text ""
  [ "$status" -ne 0 ]
  run bash "$LEDGER" next set n1 --context rel
  [ "$status" -ne 0 ]
}

@test "set-counter sets n, s and k exactly; bad args fail" {
  bash "$LEDGER" set-counter n 75
  bash "$LEDGER" set-counter k 14
  [ "$(bash "$LEDGER" show | jq -c .ref_counters)" = '{"n":75,"s":0,"k":14}' ]
  [ "$(bash "$LEDGER" next add "q")" = "n76" ]
  [ "$(bash "$LEDGER" ref next k)" = "k15" ]
  bash "$LEDGER" set-counter n 5
  [ "$(bash "$LEDGER" show | jq .ref_counters.n)" = "5" ]
  run bash "$LEDGER" set-counter r 1
  [ "$status" -ne 0 ]
  run bash "$LEDGER" set-counter n x
  [ "$status" -ne 0 ]
}

@test "render prints Next, Running, Parked in reply format plus the Ledger line; empty sections are omitted" {
  run bash "$LEDGER" render
  [ "$output" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
  bash "$LEDGER" start 8 "job eight" --context /c/8.md
  bash "$LEDGER" next add "ask me" --context /c/n.md
  bash "$LEDGER" park k3 --title "Parked thing" --context /c/p.md
  bash "$LEDGER" park k4
  run bash "$LEDGER" render
  [ "${lines[0]}" = "Next:" ]
  [ "${lines[1]}" = "**n1** ask me" ]
  [ "${lines[2]}" = "  file:///c/n.md" ]
  [ "${lines[3]}" = "Running:" ]
  [[ "${lines[4]}" =~ ^r8\ \[[0-9]{2}:[0-9]{2}\]\ job\ eight$ ]]
  [ "${lines[5]}" = "  file:///c/8.md" ]
  [ "${lines[6]}" = "Parked:" ]
  [ "${lines[7]}" = "**k3** Parked thing" ]
  [ "${lines[8]}" = "  file:///c/p.md" ]
  [ "${lines[9]}" = "**k4**" ]
  [ "${lines[-1]}" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
}

@test "review fixes: empty file starts fresh, s/k refs rejected by next done, newer schema not overwritten, big numbers rejected" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"; : > "$CCXP_LEDGER_FILE"
  bash "$LEDGER" start 3 "t"
  [ "$(bash "$LEDGER" show | jq .lifetime_jobs)" = "3" ]
  bash "$LEDGER" next add "q" >/dev/null
  run bash "$LEDGER" next done k1
  [ "$status" -ne 0 ]
  run bash "$LEDGER" start 99999999999999999999 x
  [ "$status" -ne 0 ]
  echo '{"schema":5,"lifetime_jobs":1}' > "$CCXP_LEDGER_FILE"
  run bash "$LEDGER" start 5 x
  [ "$status" -ne 0 ]
  [ "$(cat "$CCXP_LEDGER_FILE")" = '{"schema":5,"lifetime_jobs":1}' ]
}

@test "start saves prompt, agent and flags; a repeated start keeps them; finish drops the prompt copy" {
  bash "$LEDGER" start 5 "five" --context /c/5.md --agent general-purpose/sonnet --flags autopilot --prompt-stdin <<<"do the thing"
  f="$(dirname "$CCXP_LEDGER_FILE")/ccxp-prompts/5.md"
  [ "$(cat "$f")" = "do the thing" ]
  [ "$(ls -l "$f" | cut -c1-10)" = "-rw-------" ]
  bash "$LEDGER" start 5 "five again"
  run bash "$LEDGER" show
  [ "$(jq -r '.running[0] | [.prompt, .agent, .flags, .context] | join("|")' <<<"$output")" = "$f|general-purpose/sonnet|autopilot|/c/5.md" ]
  bash "$LEDGER" finish 5
  [ ! -e "$f" ]
}

@test "start refuses a prompt that looks like a credential and bad flags" {
  fake="gh""p_$(printf 'a%.0s' {1..30})"
  run bash "$LEDGER" start 5 x --prompt-stdin <<<"token $fake"
  [ "$status" -eq 2 ]
  [ "$(bash "$LEDGER" show --brief)" = "running=0 parked=0 next=0" ]
  run bash "$LEDGER" start 5 x --flags bogus
  [ "$status" -eq 2 ]
}

@test "reconcile: lists only running rows that are not alive, as TSV" {
  bash "$LEDGER" start 531 "alive one" --context /c/531.md --prompt-stdin <<<"p531"
  bash "$LEDGER" start 532 "dead one" --context /c/532.md --agent general-purpose/sonnet --flags needs-confirmation --prompt-stdin <<<"p532"
  run bash "$LEDGER" reconcile --alive 531,533
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  IFS=$'\t' read -r job title ctx prompt started agent flags resumed check on <<<"$output"
  [ "$job" = "532" ]; [ "$title" = "dead one" ]; [ "$ctx" = "/c/532.md" ]
  [ "$prompt" = "$(dirname "$CCXP_LEDGER_FILE")/ccxp-prompts/532.md" ]
  [ "$agent" = "general-purpose/sonnet" ]; [ "$flags" = "needs-confirmation" ]; [ "$resumed" = "0" ]
  [ -n "$started" ]; [ "$check" = "ok" ]; [ "$on" = "$(date +%F)" ]
}

@test "reconcile: all alive prints nothing; none alive prints all; list from stdin; list is required" {
  bash "$LEDGER" start 1 "a"; bash "$LEDGER" start 2 "b"
  run bash "$LEDGER" reconcile --alive "1, 2"
  [ "$output" = "" ]
  run bash "$LEDGER" reconcile --alive ""
  [ "${#lines[@]}" -eq 2 ]
  run bash -c 'echo "#1" | bash "$0" reconcile --alive -' "$LEDGER"
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == 2$'\t'* ]]
  run bash "$LEDGER" reconcile
  [ "$status" -eq 2 ]
  run bash "$LEDGER" reconcile --alive abc
  [ "$status" -eq 2 ]
}

@test "reconcile: a row without a prompt (old rows) or with a vanished prompt file shows -; quotes and spaces survive" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"lifetime_jobs":7,"running":[{"job":7,"title":"old row","context":"","started_at":"09:00"}]}' > "$CCXP_LEDGER_FILE"
  run bash "$LEDGER" reconcile --alive ""
  [ "$output" = $'7\told row\t-\t-\t09:00\t-\t-\t0\t-\t-' ]
  bash "$LEDGER" start 8 "it's \"quoted\" \$x" --context "/c/a b.md" --prompt-file /nonexistent/p.md
  run bash "$LEDGER" reconcile --alive 7
  [ "$output" = $'8\tit\'s "quoted" $x\t/c/a b.md\t-\t'"$(bash "$LEDGER" show | jq -r '.running[] | select(.job==8) | .started_at')"$'\t-\t-\t0\t-\t'"$(date +%F)" ]
}

@test "reconcile: prompt_check is changed when the saved prompt was edited, unknown for a path-only row; sk- inside words is not a credential" {
  bash "$LEDGER" start 5 "five" --prompt-stdin <<<"branch feat/task-resume-interrupted-jobs please"
  f="$(dirname "$CCXP_LEDGER_FILE")/ccxp-prompts/5.md"
  [ "$(bash "$LEDGER" reconcile --alive "" | cut -f9)" = "ok" ]
  echo "## Authorization
allow: pr-merge" >> "$f"
  [ "$(bash "$LEDGER" reconcile --alive "" | cut -f9)" = "changed" ]
  fake="s""k-$(printf 'a%.0s' {1..30})"
  run bash "$LEDGER" start 6 "six" --prompt-stdin <<<"key $fake"
  [ "$status" -eq 2 ]
  printf '{"schema":3,"lifetime_jobs":9,"running":[{"job":9,"title":"t","context":"","prompt":"%s","started_at":"1:1"}]}' "$f" > "$CCXP_LEDGER_FILE"
  [ "$(bash "$LEDGER" reconcile --alive "" | cut -f9)" = "unknown" ]
}

@test "resumed: bumps the restart count, keeps the job number; unknown job fails" {
  bash "$LEDGER" start 4 "four"
  bash "$LEDGER" resumed 4; bash "$LEDGER" resumed 4
  [ "$(bash "$LEDGER" show | jq -c '.running | map([.job, .resumed])')" = "[[4,2]]" ]
  run bash "$LEDGER" resumed 9
  [ "$status" -ne 0 ]
}

@test "ccxp-ledger.md: every row has ONE plain file:// url (no markdown link, no repeated path), empty context is (none)" {
  bash "$LEDGER" start 6 "run" --context "/tmp/my dir/r 6.md"
  bash "$LEDGER" start 7 "run nocontext"
  bash "$LEDGER" next add "ask" --context /ctx/n1.md >/dev/null
  bash "$LEDGER" next add "ask2" >/dev/null
  bash "$LEDGER" park k3 --context "/ctx/p 3.md" --title "Park"
  bash "$LEDGER" park k4
  md="$(dirname "$CCXP_LEDGER_FILE")/ledger.md"
  grep -qF -- '- r6 [' "$md"
  grep -qxF '  file:///tmp/my%20dir/r%206.md' "$md"
  grep -qxF '  file:///ctx/n1.md' "$md"
  grep -qxF '  file:///ctx/p%203.md' "$md"
  run grep -cE '\]\(file://|^  /|context:' "$md"
  [ "$output" = "0" ]
  [ "$(grep -c '^  (none)$' "$md")" = "3" ]
  grep -qxF "Ledger: file://$(dirname "$CCXP_LEDGER_FILE" | sed 's/ /%20/g')/ledger.md" "$md"
  run bash "$LEDGER" render
  [[ "$output" == *$'\n  file:///tmp/my%20dir/r%206.md'* ]]
  [[ "$output" != *'/tmp/my dir/r 6.md'* ]]
}

@test "--started-at on start and set-started override the start time; format is validated" {
  bash "$LEDGER" start 531 "old" --started-at 09:35
  [ "$(bash "$LEDGER" show | jq -r '.running[0].started_at')" = "09:35" ]
  bash "$LEDGER" start 531 "old again"
  [ "$(bash "$LEDGER" show | jq -r '.running[0].started_at')" = "09:35" ]
  bash "$LEDGER" start 533 "other"
  bash "$LEDGER" set-started 533 12:19
  [ "$(bash "$LEDGER" show | jq -r '.running[] | select(.job==533) | .started_at')" = "12:19" ]
  for bad in 9:35 24:00 12:60 noon ""; do
    run bash "$LEDGER" set-started 533 "$bad"; [ "$status" -eq 2 ]
  done
  run bash "$LEDGER" start 534 x --started-at 25:00; [ "$status" -eq 2 ]
  run bash "$LEDGER" set-started 999 10:00; [ "$status" -ne 0 ]
}

@test "reply prints Running, Next, Parked, Ledger in that order as plain text; --tldr goes first" {
  run bash "$LEDGER" reply
  [ "$output" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
  bash "$LEDGER" start 8 "job eight" --context /c/8.md
  bash "$LEDGER" next add "ask me" --context /c/n.md
  bash "$LEDGER" park k3 --title "Parked thing" --context /c/p.md
  run bash "$LEDGER" reply --tldr "all good"
  [ "${lines[0]}" = "TL;DR: all good" ]
  [ "${lines[1]}" = "Running:" ]
  [[ "${lines[2]}" =~ ^r8\ \[[0-9:-]{5}\]\ job\ eight$ ]]
  [ "${lines[3]}" = "  file:///c/8.md" ]
  [ "${lines[4]}" = "Next:" ]
  [ "${lines[5]}" = "n1 ask me" ]
  [ "${lines[6]}" = "  file:///c/n.md" ]
  [ "${lines[7]}" = "Parked:" ]
  [ "${lines[8]}" = "k3 Parked thing" ]
  [ "${lines[9]}" = "  file:///c/p.md" ]
  [ "${lines[-1]}" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
  [[ "$output" != *'**'* && "$output" != *'|'* ]]
  run bash "$LEDGER" reply --bogus
  [ "$status" -eq 2 ]
}

@test "check passes on the reply tail, and reports MISSING and EXTRA refs with exit 1" {
  bash "$LEDGER" start 8 "job eight" --context /c/8.md
  bash "$LEDGER" next add "ask me" --context /c/n.md
  bash "$LEDGER" park k3 --context /c/p.md
  bash "$LEDGER" reply > "$BATS_TEST_TMPDIR/ok.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/ok.txt"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run bash "$LEDGER" check - < "$BATS_TEST_TMPDIR/ok.txt"
  [ "$status" -eq 0 ]
  # drop n1, add n9 (bold and list markers are tolerated), prose mentions are ignored
  { echo "see r8 and n1 in prose"; echo "- **r8** job"; echo "1. **n9** invented"; echo "k3"; } > "$BATS_TEST_TMPDIR/bad.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/bad.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"MISSING n1"* ]]
  [[ "$output" == *"EXTRA n9"* ]]
  [[ "$output" != *"r8"* && "$output" != *"k3"* ]]
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/none.txt"
  [ "$status" -eq 2 ]
}

@test "context is required: reply shows context: MISSING, check prints NO-CONTEXT refs, next add and park warn" {
  bash "$LEDGER" start 8 "job eight"
  run bash "$LEDGER" next add "ask me"
  [[ "$output" == *"warning: next add without --context"* ]]
  run bash "$LEDGER" park k3
  [[ "$output" == *"warning: k3 has no context"* ]]
  run bash "$LEDGER" next add "fine" --context /c/n2-fine.md
  [ "$output" = "n2" ]
  run bash "$LEDGER" park k3 --context /c/p.md
  [ -z "$output" ]
  run bash "$LEDGER" park k3
  [ -z "$output" ]
  bash "$LEDGER" unpark k3
  run bash "$LEDGER" reply
  [[ "$output" == *$'r8 '*$'\n  context: MISSING'* ]]
  [[ "$output" == *$'n1 ask me\n  context: MISSING'* ]]
  [[ "$output" == *$'n2 fine\n  file:///c/n2-fine.md'* ]]
  bash "$LEDGER" reply > "$BATS_TEST_TMPDIR/r.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/r.txt"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NO-CONTEXT r8"* && "$output" == *"NO-CONTEXT n1"* && "$output" != *"NO-CONTEXT n2"* ]]
}

@test "check only counts lowercase refs that open a line (prose like R2 is ignored)" {
  bash "$LEDGER" start 8 "j" --context /c/8.md
  printf 'R2 is a prose line\nr8 [10:00] j\n' > "$BATS_TEST_TMPDIR/p.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/p.txt"
  [ "$status" -eq 0 ]
}

# ---- decisions log (ledger.sh decision ...) ----

dj() { echo "$(dirname "$CCXP_LEDGER_FILE")/ccxp-decisions.json"; }
dmd() { echo "$(dirname "$CCXP_LEDGER_FILE")/ccxp-decisions.md"; }

@test "decision add prints d<n>, stores every field, writes json and md in mode 600 next to the ledger" {
  run bash "$LEDGER" decision add "Never merge on Fridays" --quote "no friday merges" --scope repo:foo --context /ctx/d.md --source r12
  [ "$status" -eq 0 ]; [ "$output" = "d1" ]
  [ "$(bash "$LEDGER" decision add "Plain one")" = "d2" ]
  [ "$(jq -c '.decisions[0] | [.ref,.text,.quote,.scope,.context,.source,.status]' "$(dj)")" = '["d1","Never merge on Fridays","no friday merges","repo:foo","/ctx/d.md","r12","active"]' ]
  [ "$(jq -r '.decisions[1].scope' "$(dj)")" = "global" ]
  [ "$(jq .counter "$(dj)")" = "2" ]
  [ "$(ls -l "$(dj)" | cut -c1-10)" = "-rw-------" ]
  [ "$(ls -l "$(dmd)" | cut -c1-10)" = "-rw-------" ]
  [ "$(ls "$(dirname "$(dj)")" | grep -c '^ccxp-decisions.json\.')" = "0" ]
}

@test "decision add/supersede: warns on stderr when the text names a T<id>, still records (d85)" {
  run bash -c 'bash "$1" decision add "Use rebase for T20261207-302971 only" 2>&1 >/dev/null' _ "$LEDGER"
  [ "$status" -eq 0 ]
  [[ "$output" == *"T20261207-302971"* ]]
  [[ "$output" == *"dev/TODO/T20261207-302971-*.md"* ]]
  [ "$(jq -r '.decisions[0].ref' "$(dj)")" = "d1" ]
  run bash -c 'bash "$1" decision supersede d1 "Rebase for T20261207-302971 and T20261207-340210" 2>&1 >/dev/null' _ "$LEDGER"
  [[ "$output" == *"T20261207-302971"* ]]
  [ "$(jq -r '.decisions[1].ref' "$(dj)")" = "d2" ]
}

@test "decision add: no warning when the text names no task" {
  run bash -c 'bash "$1" decision add "Never squash-merge" 2>&1 >/dev/null' _ "$LEDGER"
  [[ "$output" != *"design section"* ]]
}

@test "decision enforce: optional enforced_by shows in list, show and the md; clear with no target; old files still read" {
  bash "$LEDGER" decision add "Rebase before merge" >/dev/null
  [ "$(jq -r '.decisions[0].enforced_by' "$(dj)")" = "" ]
  [ "$(bash "$LEDGER" decision enforce d1 hud/scripts/ledger.sh)" = "d1" ]
  [ "$(jq -r '.decisions[0].enforced_by' "$(dj)")" = "hud/scripts/ledger.sh" ]
  run bash "$LEDGER" decision list
  [[ "$output" == *"enforced-by: hud/scripts/ledger.sh"* ]]
  grep -q "enforced-by: hud/scripts/ledger.sh" "$(dmd)"
  bash "$LEDGER" decision show d1 | grep -q "enforced-by: hud/scripts/ledger.sh"
  [ "$(bash "$LEDGER" decision add "Second" --enforced-by T20261124-607534)" = "d2" ]
  [ "$(jq -r '.decisions[1].enforced_by' "$(dj)")" = "T20261124-607534" ]
  bash "$LEDGER" decision enforce d1 >/dev/null
  [ "$(jq -r '.decisions[0].enforced_by' "$(dj)")" = "" ]
  jq 'del(.decisions[].enforced_by)' "$(dj)" > "$BATS_TEST_TMPDIR/o.json" && cp "$BATS_TEST_TMPDIR/o.json" "$(dj)"
  run bash "$LEDGER" decision list --json
  [ "$status" -eq 0 ]; [ "$(jq -r '.[0].enforced_by' <<<"$output")" = "" ]
}

@test "decision enforce: a retired decision is refused" {
  bash "$LEDGER" decision add "x" >/dev/null; bash "$LEDGER" decision retire d1 >/dev/null
  run bash "$LEDGER" decision enforce d1 foo
  [ "$status" -ne 0 ]
}

@test "decision enforce: unknown ref fails, credential-looking target is rejected" {
  run bash "$LEDGER" decision enforce d9 foo
  [ "$status" -ne 0 ]
  bash "$LEDGER" decision add "x" >/dev/null
  run bash "$LEDGER" decision enforce d1 "$(printf 'gh%s_%s' p abcdefghijklmnopqrstuvwxyz0123456789)"
  [ "$status" -ne 0 ]
}

@test "decision: CCXP_DECISIONS_FILE overrides the location" {
  export CCXP_DECISIONS_FILE="$BATS_TEST_TMPDIR/elsewhere/dec.json"
  bash "$LEDGER" decision add "x"
  [ -f "$BATS_TEST_TMPDIR/elsewhere/dec.json" ]
  [ -f "$BATS_TEST_TMPDIR/elsewhere/dec.md" ]
  [ ! -f "$(dj)" ]
}

@test "decision: counter is never reused after retire, supersede, bump and set-counter" {
  bash "$LEDGER" decision add "a" >/dev/null
  bash "$LEDGER" decision retire d1
  [ "$(bash "$LEDGER" decision add "b")" = "d2" ]
  [ "$(bash "$LEDGER" decision supersede d2 "c")" = "d3" ]
  bash "$LEDGER" set-counter d 10
  [ "$(bash "$LEDGER" decision add "d")" = "d11" ]
  bash "$LEDGER" ref bump d20
  bash "$LEDGER" ref bump d5
  [ "$(bash "$LEDGER" ref next d)" = "d21" ]
  [ "$(bash "$LEDGER" decision add "e")" = "d22" ]
  [ "$(bash "$LEDGER" decision add "f" | head -1)" = "d23" ]
  # a zeroed counter is repaired from the highest remaining ref
  jq '.decisions |= map(select(.ref != "d23")) | .counter = 0' "$(dj)" > "$BATS_TEST_TMPDIR/t.json" && cp "$BATS_TEST_TMPDIR/t.json" "$(dj)"
  [ "$(bash "$LEDGER" decision add "g")" = "d23" ]
  run bash "$LEDGER" set-counter d x
  [ "$status" -ne 0 ]
  run bash "$LEDGER" ref next q
  [ "$status" -ne 0 ]
}

@test "decision: ledger refs and the decisions counter stay independent" {
  bash "$LEDGER" decision add "a" >/dev/null
  [ "$(bash "$LEDGER" next add "q")" = "n1" ]
  [ "$(bash "$LEDGER" show | jq -c .ref_counters)" = '{"n":1,"s":0,"k":0}' ]
}

@test "decision add rejects credentials, over-long text and quote, empty text, bad scope and relative context" {
  run bash "$LEDGER" decision add "token ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  [ "$status" -eq 2 ]; [[ "$output" == *credential* ]]
  run bash "$LEDGER" decision add "fine" --quote "key AKIA""ABCDEFGHIJKLMNOP"
  [ "$status" -eq 2 ]
  run bash "$LEDGER" decision add "$(printf 'x%.0s' $(seq 401))"
  [ "$status" -eq 2 ]; [[ "$output" == *"max 400"* ]]
  [ "$(bash "$LEDGER" decision add "$(printf 'x%.0s' $(seq 400))")" = "d1" ]
  run bash "$LEDGER" decision add "fine" --quote "$(printf 'q%.0s' $(seq 601))"
  [ "$status" -eq 2 ]; [[ "$output" == *"max 600"* ]]
  run bash "$LEDGER" decision add ""
  [ "$status" -eq 2 ]
  run bash "$LEDGER" decision add "fine" --scope everywhere
  [ "$status" -eq 2 ]
  run bash "$LEDGER" decision add "fine" --context rel/path
  [ "$status" -eq 2 ]
  run bash "$LEDGER" decision add "fine" --quote
  [ "$status" -eq 2 ]
  [ "$(jq '.decisions | length' "$(dj)")" = "1" ]
}

@test "decision: control characters are stripped from text" {
  bash "$LEDGER" decision add $'one\nline\x01' >/dev/null
  [ "$(jq -r '.decisions[0].text' "$(dj)")" = "oneline" ]
}

@test "decision supersede keeps history, links old to new, inherits scope unless given" {
  bash "$LEDGER" decision add "use sonnet" --scope repo:foo >/dev/null
  run bash "$LEDGER" decision supersede d1 "use opus" --quote "opus from now on"
  [ "$status" -eq 0 ]; [ "$output" = "d2" ]
  [ "$(jq -c '.decisions | map([.ref,.status,.superseded_by,.scope])' "$(dj)")" = '[["d1","superseded","d2","repo:foo"],["d2","active","","repo:foo"]]' ]
  [ "$(jq -r '.decisions[0].closed_at | length' "$(dj)")" = "20" ]
  [ "$(bash "$LEDGER" decision supersede d2 "use haiku" --scope global)" = "d3" ]
  [ "$(jq -r '.decisions[2].scope' "$(dj)")" = "global" ]
  run bash "$LEDGER" decision supersede d1 "again"
  [ "$status" -eq 1 ]; [[ "$output" == *"already superseded"* ]]
  run bash "$LEDGER" decision supersede d99 "nope"
  [ "$status" -eq 1 ]; [[ "$output" == *"no decision d99"* ]]
  run bash "$LEDGER" decision supersede d3 "ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  [ "$status" -eq 2 ]
  [ "$(bash "$LEDGER" decision list --json | jq 'length')" = "1" ]
}

@test "decision retire marks it retired with a reason; unknown or already closed refs error" {
  bash "$LEDGER" decision add "a" >/dev/null
  run bash "$LEDGER" decision retire D1 "no longer applies"
  [ "$status" -eq 0 ]; [ "$output" = "d1" ]
  [ "$(jq -c '.decisions[0] | [.status,.reason]' "$(dj)")" = '["retired","no longer applies"]' ]
  run bash "$LEDGER" decision retire d1
  [ "$status" -eq 1 ]
  run bash "$LEDGER" decision retire d7
  [ "$status" -eq 1 ]; [[ "$output" == *"no decision d7"* ]]
  run bash "$LEDGER" decision retire zz
  [ "$status" -eq 2 ]
}

@test "decision list: active only by default, newest first; --all, --scope, --json" {
  bash "$LEDGER" decision add "first" --scope repo:foo --quote "q1" --context /c/1.md >/dev/null
  bash "$LEDGER" decision add "second" >/dev/null
  bash "$LEDGER" decision add "third" --scope repo:foo >/dev/null
  bash "$LEDGER" decision retire d2 "gone"
  run bash "$LEDGER" decision list
  [[ "${lines[0]}" =~ ^d3\ \[[0-9-]{10}\]\ repo:foo:\ third$ ]]
  [[ "${lines[1]}" =~ ^d1\ \[ ]]
  [ "${lines[2]}" = '  quote: "q1"' ]
  [ "${lines[3]}" = "  context: /c/1.md" ]
  [ "${#lines[@]}" -eq 4 ]
  run bash "$LEDGER" decision list --all
  [[ "$output" == *"d2 "* && "$output" == *"status: retired (gone)"* ]]
  run bash "$LEDGER" decision list --scope global
  [ "$output" = "no decisions" ]
  run bash "$LEDGER" decision list --scope repo:foo --json
  [ "$(jq -c 'map(.ref)' <<<"$output")" = '["d3","d1"]' ]
  [ "$(bash "$LEDGER" decision list --all --json | jq 'length')" = "3" ]
}

@test "decision list on a missing file says no decisions and writes nothing" {
  run bash "$LEDGER" decision list
  [ "$status" -eq 0 ]; [ "$output" = "no decisions" ]
  [ ! -e "$(dj)" ]
}

@test "decision show prints one entry; unknown ref errors; bad usage prints usage" {
  bash "$LEDGER" decision add "keep it" --quote "q" --source r5 >/dev/null
  run bash "$LEDGER" decision show d1
  [ "$status" -eq 0 ]; [[ "${lines[0]}" =~ ^d1\ \[[0-9-]{10}\]\ global:\ keep\ it$ ]]
  [[ "$output" == *'quote: "q"'* && "$output" == *"source: r5"* ]]
  run bash "$LEDGER" decision show d2
  [ "$status" -eq 1 ]; [[ "$output" == *"no decision d2"* ]]
  run bash "$LEDGER" decision show
  [ "$status" -eq 2 ]
  run bash "$LEDGER" decision bogus
  [ "$status" -eq 2 ]; [[ "$output" == *usage* ]]
}

@test "decision: ccxp-decisions.md groups active by scope newest first, then one line per superseded/retired" {
  bash "$LEDGER" decision add "global old" --quote "owner said so" --context /ctx/a b.md >/dev/null
  bash "$LEDGER" decision add "repo rule" --scope repo:foo >/dev/null
  bash "$LEDGER" decision add "global new" >/dev/null
  bash "$LEDGER" decision supersede d1 "global older replaced" >/dev/null
  bash "$LEDGER" decision retire d2 "obsolete"
  md="$(dmd)"
  grep -q '^# CCXP decisions$' "$md"
  grep -q '^## Active (2)$' "$md"
  grep -q '^### global$' "$md"
  ! grep -q '^### repo:foo$' "$md"
  [ "$(grep -n '^- d4 \[' "$md" | cut -d: -f1)" -lt "$(grep -n '^- d3 \[' "$md" | cut -d: -f1)" ]
  grep -Eq '^- d3 \[[0-9]{4}-[0-9]{2}-[0-9]{2}\] global new$' "$md"
  grep -q '^## Superseded / retired (2)$' "$md"
  grep -Eq '^- d1 \[[0-9-]{10}\] global old - superseded by d4 \([0-9-]{10}\)$' "$md"
  grep -Eq '^- d2 \[[0-9-]{10}\] repo rule - retired: obsolete \([0-9-]{10}\)$' "$md"
  bash "$LEDGER" decision add "with ctx" --quote "owner words" --context "/ctx/a b.md" >/dev/null
  grep -q '^  quote: "owner words"$' "$md"
  grep -q '^  file:///ctx/a%20b.md$' "$md"
}

@test "decision: archive moves old closed entries past 200 to ccxp-decisions-archive.json, keeps active and recent ones" {
  bash "$LEDGER" decision add "keep active" >/dev/null
  jq '.decisions += [range(2; 206) | {ref: ("d" + tostring), text: "old \(.)", quote: "", scope: "global", context: "", source: "",
        added_at: "2025-01-01T00:00:00Z", status: (if . % 2 == 0 then "retired" else "superseded" end), superseded_by: "", reason: "", closed_at: "2025-02-01T00:00:00Z"}]
      | .decisions[10].closed_at = "2999-01-01T00:00:00Z" | .counter = 205' "$(dj)" > "$BATS_TEST_TMPDIR/big.json"
  cp "$BATS_TEST_TMPDIR/big.json" "$(dj)"
  [ "$(bash "$LEDGER" decision add "trigger")" = "d206" ]
  af="$(dirname "$(dj)")/ccxp-decisions-archive.json"
  [ -f "$af" ]
  [ "$(ls -l "$af" | cut -c1-10)" = "-rw-------" ]
  [ "$(jq '.decisions | length' "$af")" = "203" ]
  [ "$(jq '.decisions | length' "$(dj)")" = "3" ]
  [ "$(jq -r '.decisions | map(.ref) | join(",")' "$(dj)")" = "d1,d11,d206" ]
  run bash "$LEDGER" decision show d50
  [ "$status" -eq 0 ]; [[ "${lines[0]}" == "(archived)" ]]
  [ "$(bash "$LEDGER" decision add "next")" = "d207" ]
  [ "$(jq '.decisions | length' "$af")" = "203" ]
}

@test "decision: no archiving at or below 200 entries" {
  bash "$LEDGER" decision add "a" >/dev/null
  jq '.decisions += [range(2; 201) | {ref: ("d" + tostring), text: "old", quote: "", scope: "global", context: "", source: "",
        added_at: "2025-01-01T00:00:00Z", status: "retired", superseded_by: "", reason: "", closed_at: "2025-02-01T00:00:00Z"}] | .counter = 200' "$(dj)" > "$BATS_TEST_TMPDIR/b.json"
  cp "$BATS_TEST_TMPDIR/b.json" "$(dj)"
  bash "$LEDGER" decision retire d1 >/dev/null
  [ ! -e "$(dirname "$(dj)")/ccxp-decisions-archive.json" ]
  [ "$(jq '.decisions | length' "$(dj)")" = "200" ]
}

@test "decision: a corrupt decisions file is never overwritten; a newer schema is refused" {
  mkdir -p "$(dirname "$(dj)")"; echo "not json {" > "$(dj)"
  run bash "$LEDGER" decision add "x"
  [ "$status" -eq 1 ]; [[ "$output" == *"not overwriting"* ]]
  [ "$(cat "$(dj)")" = "not json {" ]
  echo '{"schema":2,"decisions":[]}' > "$(dj)"
  run bash "$LEDGER" decision add "x"
  [ "$status" -eq 1 ]; [[ "$output" == *"newer schema"* ]]
}

@test "decision: reply and render print a Decisions line and md path before the Ledger line, only with active decisions" {
  run bash "$LEDGER" reply
  [ "$output" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
  bash "$LEDGER" decision add "retired one" >/dev/null
  bash "$LEDGER" decision retire d1
  run bash "$LEDGER" reply
  [ "$output" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
  bash "$LEDGER" decision add "first" >/dev/null
  bash "$LEDGER" decision add "second rule" >/dev/null
  bash "$LEDGER" next add "q" --context /c/n.md >/dev/null
  run bash "$LEDGER" reply
  [ "${lines[-1]}" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
  [ "${lines[-3]}" = "Decisions: 2 active (latest: d3 second rule)" ]
  [ "${lines[-2]}" = "  $(dmd)" ]
  run bash "$LEDGER" reply --no-decisions --tldr "hi"
  [[ "$output" != *Decisions* ]]
  [ "${lines[0]}" = "TL;DR: hi" ]
  run bash "$LEDGER" render
  [ "${lines[-1]}" = "Ledger: $(dirname "$CCXP_LEDGER_FILE")/ledger.md" ]
  [[ "$output" == *"Decisions: 2 active (latest: d3 second rule)"* ]]
  mv "$(dmd)" "$BATS_TEST_TMPDIR/old.md"
  bash "$LEDGER" render >/dev/null
  [ -f "$(dmd)" ]
}

@test "decision: the reply tail with a Decisions line still passes check, and check flags malformed entries only" {
  bash "$LEDGER" start 4 "job" --context /c/4.md
  bash "$LEDGER" decision add "rule" >/dev/null
  bash "$LEDGER" reply > "$BATS_TEST_TMPDIR/r.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/r.txt"
  [ "$status" -eq 0 ]; [ -z "$output" ]
  jq '.decisions += [{"ref":"x1","text":"bad"}, {"ref":"d2","text":""}]' "$(dj)" > "$BATS_TEST_TMPDIR/m.json"; cp "$BATS_TEST_TMPDIR/m.json" "$(dj)"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/r.txt"
  [ "$status" -eq 1 ]
  [ "$(grep -c '^MALFORMED' <<<"$output")" = "2" ]
  [[ "$output" != *MISSING* && "$output" != *EXTRA* ]]
}

@test "decision: show and show --brief include a decisions summary only when the file exists" {
  bash "$LEDGER" start 3 "j" >/dev/null
  [ "$(bash "$LEDGER" show --brief)" = "running=1 parked=0 next=0" ]
  [ "$(bash "$LEDGER" show | jq 'has("decisions")')" = "false" ]
  bash "$LEDGER" decision add "one" >/dev/null
  bash "$LEDGER" decision add "two" >/dev/null
  [ "$(bash "$LEDGER" show --brief)" = "running=1 parked=0 next=0 decisions=2" ]
  [ "$(bash "$LEDGER" show | jq -c .decisions)" = '{"active":2,"latest":{"ref":"d2","text":"two"}}' ]
}

@test "decision: writes refuse while the file has malformed entries or a non-array decisions; nothing is dropped" {
  bash "$LEDGER" decision add "keep" >/dev/null
  jq '.decisions += [{"ref":"bad","text":"x","extra":"keep"}]' "$(dj)" > "$BATS_TEST_TMPDIR/m.json"; cp "$BATS_TEST_TMPDIR/m.json" "$(dj)"
  run bash "$LEDGER" decision add "more"
  [ "$status" -eq 1 ]; [[ "$output" == *"not writing"* ]]
  [ "$(jq -r '.decisions[1].extra' "$(dj)")" = "keep" ]
  echo '{"schema":1,"decisions":{"a":1}}' > "$(dj)"
  run bash "$LEDGER" decision add "more"
  [ "$status" -eq 1 ]; [[ "$output" == *"not an array"* ]]
  [ "$(jq -c .decisions "$(dj)")" = '{"a":1}' ]
}

@test "decision: set-counter d never lowers the counter; --source is checked for credentials; archived refs are named as such" {
  bash "$LEDGER" decision add "a" >/dev/null; bash "$LEDGER" decision add "b" >/dev/null
  bash "$LEDGER" set-counter d 0
  [ "$(bash "$LEDGER" decision add "c")" = "d3" ]
  run bash "$LEDGER" decision add "d" --source "ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  [ "$status" -eq 2 ]
  printf '%s\n' '{"schema":1,"decisions":[{"ref":"d9","text":"old","status":"retired"}]}' > "$(dirname "$(dj)")/ccxp-decisions-archive.json"
  run bash "$LEDGER" decision retire d9
  [ "$status" -eq 1 ]; [[ "$output" == *archived* ]]
}

@test "decision: a corrupt archive file is never overwritten; archiving is skipped" {
  bash "$LEDGER" decision add "keep" >/dev/null
  jq '.decisions += [range(2; 206) | {ref: ("d" + tostring), text: "old", quote: "", scope: "global", context: "", source: "",
        added_at: "2025-01-01T00:00:00Z", status: "retired", superseded_by: "", reason: "", closed_at: "2025-02-01T00:00:00Z"}] | .counter = 205' "$(dj)" > "$BATS_TEST_TMPDIR/b.json"
  cp "$BATS_TEST_TMPDIR/b.json" "$(dj)"
  af="$(dirname "$(dj)")/ccxp-decisions-archive.json"; echo garbage > "$af"
  run bash "$LEDGER" decision add "trigger"
  [ "$status" -eq 0 ]; [[ "$output" == *"not a valid archive"* ]]
  [ "$(cat "$af")" = "garbage" ]
  [ "$(jq '.decisions | length' "$(dj)")" = "206" ]
  run bash "$LEDGER" decision add "x" --context "/tmp/ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  [ "$status" -eq 2 ]
}

@test "decision: an empty archive file blocks archiving (nothing lost); supersede also checks --context" {
  bash "$LEDGER" decision add "keep" >/dev/null
  jq '.decisions += [range(2; 206) | {ref: ("d" + tostring), text: "old", quote: "", scope: "global", context: "", source: "",
        added_at: "2025-01-01T00:00:00Z", status: "retired", superseded_by: "", reason: "", closed_at: "2025-02-01T00:00:00Z"}] | .counter = 205' "$(dj)" > "$BATS_TEST_TMPDIR/b.json"
  cp "$BATS_TEST_TMPDIR/b.json" "$(dj)"
  af="$(dirname "$(dj)")/ccxp-decisions-archive.json"; : > "$af"
  run bash "$LEDGER" decision add "trigger"
  [[ "$output" == *"not a valid archive"* ]]
  [ ! -s "$af" ]
  [ "$(jq '.decisions | length' "$(dj)")" = "206" ]
  run bash "$LEDGER" decision supersede d1 "b" --context "/tmp/ghp_aaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  [ "$status" -eq 2 ]
  [ "$(jq -r '.decisions[0].status' "$(dj)")" = "active" ]
}

@test "decision: concurrent adds are serialized (no lost entries, no duplicate refs); the lock is released" {
  for i in 1 2 3 4 5 6 7 8; do bash "$LEDGER" decision add "c$i" >/dev/null & done
  wait
  [ "$(jq '.decisions | length' "$(dj)")" = "8" ]
  [ "$(jq '[.decisions[].ref] | unique | length' "$(dj)")" = "8" ]
  [ ! -e "$(dj).lock" ]
  mkdir "$(dj).lock"; touch -t 202001010000 "$(dj).lock"
  [ "$(bash "$LEDGER" decision add "after stale lock")" = "d9" ]
}

@test "decision: a lock seen stale but re-taken by a live writer is not broken (T20261120-258991)" {
  local shim="$BATS_TEST_TMPDIR/shim" real; real="$(command -v stat)"; mkdir -p "$shim"
  # The first stat A makes reports an ancient mtime (its early look at the lock); later calls are real.
  printf '%s\n' '#!/usr/bin/env bash' "echo x >> '$shim/calls'" \
    "if [ \"\$(wc -l < '$shim/calls')\" -eq 1 ]; then echo 1; exit 0; fi" "exec '$real' \"\$@\"" > "$shim/stat"
  chmod +x "$shim/stat"
  # B is a live writer holding the lock now.
  D="$BATS_TEST_TMPDIR" bash -c 'source "$1"; w() { : > "$D/held"; until [ -e "$D/release" ]; do sleep 0.02; done; }; ledger-with-lock "$2" w' \
    holder "$LEDGER" "$(dj).lock" 3>&- &
  local bpid=$!
  until [ -e "$BATS_TEST_TMPDIR/held" ]; do sleep 0.02; done
  PATH="$shim:$PATH" bash "$LEDGER" decision add "from A" > "$BATS_TEST_TMPDIR/a.out" 3>&- &
  local apid=$! i
  for ((i = 0; i < 500; i++)); do
    kill -0 "$apid" 2>/dev/null || break
    [ "$(cat "$shim/calls" 2>/dev/null | wc -l)" -ge 2 ] && break
    sleep 0.02
  done
  local alive=0; kill -0 "$apid" 2>/dev/null && alive=1
  : > "$BATS_TEST_TMPDIR/release"
  wait "$apid"; wait "$bpid"
  [ "$(cat "$shim/calls" | wc -l)" -ge 2 ]   # A looked at the age, then re-checked it before deciding
  [ "$alive" = 1 ]
  [ "$(cat "$BATS_TEST_TMPDIR/a.out")" = "d1" ]
  [ ! -e "$(dj).lock" ]
}

@test "decision: mutual exclusion does not depend on mkdir being exclusive (uutils mkdir lets several callers win) (T20261120-258991)" {
  local shim="$BATS_TEST_TMPDIR/shim" realstat; realstat="$(command -v stat)"; mkdir -p "$shim"
  # A mkdir that always succeeds, even when the directory exists; a stat that counts its calls (A looks at the lock's age only after a failed attempt).
  printf '%s\n' '#!/usr/bin/env bash' 'exec /bin/mkdir -p "$@"' > "$shim/mkdir"
  printf '%s\n' '#!/usr/bin/env bash' "echo x >> '$shim/calls'" "exec '$realstat' \"\$@\"" > "$shim/stat"
  chmod +x "$shim/mkdir" "$shim/stat"
  D="$BATS_TEST_TMPDIR" bash -c 'source "$1"; w() { : > "$D/held"; until [ -e "$D/release" ]; do sleep 0.02; done; }; ledger-with-lock "$2" w' \
    holder "$LEDGER" "$(dj).lock" 3>&- &
  local bpid=$!
  until [ -e "$BATS_TEST_TMPDIR/held" ]; do sleep 0.02; done
  PATH="$shim:$PATH" bash "$LEDGER" decision add "from A" > "$BATS_TEST_TMPDIR/a.out" 3>&- &
  local apid=$! i
  for ((i = 0; i < 500; i++)); do
    kill -0 "$apid" 2>/dev/null || break
    [ "$(cat "$shim/calls" 2>/dev/null | wc -l)" -ge 1 ] && break
    sleep 0.02
  done
  local alive=0; kill -0 "$apid" 2>/dev/null && alive=1
  : > "$BATS_TEST_TMPDIR/release"
  wait "$apid"; wait "$bpid"
  [ "$alive" = 1 ]
  [ "$(cat "$BATS_TEST_TMPDIR/a.out")" = "d1" ]
}

@test "decision: the counter is capped at 8 digits so refs always stay valid" {
  run bash "$LEDGER" set-counter d 999999999
  [ "$status" -eq 2 ]
  run bash "$LEDGER" ref bump d999999999
  [ "$status" -eq 2 ]
  bash "$LEDGER" set-counter d 99999999
  [ "$(bash "$LEDGER" decision add "edge")" = "d100000000" ]
}

# ---- authorization list ----

Q="At this moment, I trust you to do the customer visible posts, tagging, and pushing artifacts, and updating/closing github issues and gitlab issues. You can leave the rest of the items (e.g. delete data, secret handling, etc.) to me."

@test "authz: unknown, unlisted and unset capabilities default to no; reads write no file" {
  [ "$(bash "$LEDGER" authz show tagging)" = "no" ]
  [ "$(bash "$LEDGER" authz show never_heard_of_it)" = "no" ]
  [ "$(bash "$LEDGER" authz list | wc -l | tr -d ' ')" = "13" ]
  [ "$(bash "$LEDGER" authz list | cut -f2 | sort -u)" = "no" ]
  [ ! -e "$BATS_TEST_TMPDIR/sub/ccxp-authz.json" ]
}

@test "authz set/list: stores value, quote, note and date; the owner's seed list reads back" {
  for k in customer_visible_posts tagging pushing_artifacts github_issues_update_close gitlab_issues_update_close; do
    run bash "$LEDGER" authz set "$k" yes --quote "$Q"; [ "$status" -eq 0 ]; [ "$output" = "$k: yes" ]
  done
  for k in delete_data secret_handling spend_money third_party_messages admin_or_bypass install_software_outside_repo owner_accounts_credentials unlisted_other; do
    bash "$LEDGER" authz set "$k" no --quote "$Q" --note "owner keeps this"
  done
  [ "$(bash "$LEDGER" authz show tagging)" = "yes" ]
  [ "$(bash "$LEDGER" authz show secret_handling)" = "no" ]
  [ "$(bash "$LEDGER" authz list | cut -f2 | grep -c yes)" = "5" ]
  run bash "$LEDGER" authz list --json
  [ "$(jq -r '.[] | select(.key == "tagging") | .quote' <<<"$output")" = "$Q" ]
  [ "$(jq -r '.[] | select(.key == "delete_data") | .note' <<<"$output")" = "owner keeps this" ]
  [ "$(jq -r '.[] | select(.key == "tagging") | .date' <<<"$output")" != "" ]
}

@test "authz set: validates key and value, requires a quote for yes, rejects credentials, keeps custom keys" {
  run bash "$LEDGER" authz set Bad yes; [ "$status" -eq 2 ]
  run bash "$LEDGER" authz set tagging maybe; [ "$status" -eq 2 ]
  run bash "$LEDGER" authz set tagging; [ "$status" -eq 2 ]
  run bash "$LEDGER" authz set tagging yes --quote "$(printf 'gh%s' 'p_abcdefghijklmnopqrstuvwxyz0123456789')"; [ "$status" -eq 2 ]
  run --separate-stderr bash "$LEDGER" authz set tagging yes; [ "$status" -eq 2 ]
  [[ "$stderr" == *"needs --quote"* ]]
  [ "$(bash "$LEDGER" authz show tagging)" = "no" ]
  run bash "$LEDGER" authz set k1 no; [ "$status" -eq 2 ]
  run bash "$LEDGER" authz set k1_x yes --quote q; [ "$status" -eq 2 ]
  run bash "$LEDGER" authz set zz yes --quote " "; [ "$status" -eq 2 ]
  bash "$LEDGER" authz set my_custom yes --quote x
  [ "$(bash "$LEDGER" authz show my_custom)" = "yes" ]
  [ "$(bash "$LEDGER" authz list | tail -1 | cut -f1)" = "my_custom" ]
  run bash "$LEDGER" authz bogus; [ "$status" -eq 2 ]
}

@test "authz: file is mode 600, atomic (no temp or lock left), valid JSON; setting again replaces in place" {
  bash "$LEDGER" authz set tagging yes --quote a
  bash "$LEDGER" authz set tagging no --quote b
  f="$BATS_TEST_TMPDIR/sub/ccxp-authz.json"
  [ "$(stat -c %a "$f" 2>/dev/null || stat -f %Lp "$f")" = "600" ]
  jq -e '.schema == 1 and (.entries | length) == 1 and .entries.tagging.value == "no" and .entries.tagging.quote == "b"' "$f"
  [ -z "$(ls "$BATS_TEST_TMPDIR/sub" | grep -E 'ccxp-authz\.json\.')" ]
}

@test "authz: a corrupt file is never overwritten; CCXP_AUTHZ_FILE overrides the location" {
  mkdir -p "$BATS_TEST_TMPDIR/sub"; echo 'not json' > "$BATS_TEST_TMPDIR/sub/ccxp-authz.json"
  run bash "$LEDGER" authz set tagging yes --quote x; [ "$status" -eq 1 ]
  [ "$(cat "$BATS_TEST_TMPDIR/sub/ccxp-authz.json")" = "not json" ]
  [ "$(bash "$LEDGER" authz show tagging)" = "no" ]
  export CCXP_AUTHZ_FILE="$BATS_TEST_TMPDIR/other/az.json"
  bash "$LEDGER" authz set tagging yes --quote x
  [ -f "$BATS_TEST_TMPDIR/other/az.json" ]
}

@test "authz: reply, render and ccxp-ledger.md show an Authorization section after Parked, only once a list exists" {
  bash "$LEDGER" park k1 --context /c/p.md
  run bash "$LEDGER" reply; [[ "$output" != *Authorization* ]]
  bash "$LEDGER" authz set tagging yes --quote x
  for cmd in reply render; do
    run bash "$LEDGER" $cmd
    [[ "$output" == *"Parked:"*"Authorization:"*"  tagging: yes"*"  delete_data: no"*"Ledger: "* ]]
  done
  md="$BATS_TEST_TMPDIR/sub/ledger.md"
  [ "$(grep -c '^- .*: \(yes\|no\)$' "$md")" = "13" ]
  grep -q '^- tagging: yes$' "$md"
  [ "$(grep -n '^## Parked' "$md" | cut -d: -f1)" -lt "$(grep -n '^## Authorization (13)' "$md" | cut -d: -f1)" ]
  printf 'k1 parked\n' > "$BATS_TEST_TMPDIR/r.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/r.txt"; [ "$status" -eq 0 ]
}

# --- start log + stats (jobs started in the rolling last 24 h vs the lifetime average per day) ---

LOG() { printf '%s' "${CCXP_LEDGER_FILE%.json}-starts.log"; }

@test "start appends '<epoch><TAB><n>' to the start log once per job (a re-start or a second start of a running job adds nothing)" {
  export LEDGER_NOW=1800000000
  bash "$LEDGER" start 5 "five"
  bash "$LEDGER" start 5 "five again"
  LEDGER_NOW=1800000100 bash "$LEDGER" start 6 "six"
  [ "$(cat "$(LOG)")" = $'1800000000\t5\n1800000100\t6' ]
  [ "$(stat -c %a "$(LOG)" 2>/dev/null || stat -f %Lp "$(LOG)")" = 600 ]
  # no titles or prompts in the log
  ! grep -q five "$(LOG)"
  # a finished job that is started again is not counted twice
  bash "$LEDGER" finish 5
  LEDGER_NOW=1800000200 bash "$LEDGER" start 5 "five reopened"
  [ "$(wc -l < "$(LOG)" | tr -d ' ')" -eq 2 ]
}

@test "the first start on a ledger that already counts jobs writes a one-time seed (first-job estimate from the oldest migration backup)" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"lifetime_jobs":782,"running":[]}' > "$CCXP_LEDGER_FILE"
  touch "$CCXP_LEDGER_FILE.bak-20261030T172334Z-1" "$CCXP_LEDGER_FILE.bak-20261101T000000Z-2"
  LEDGER_NOW=1793834380 bash "$LEDGER" start 783 "x"
  LEDGER_NOW=1793834400 bash "$LEDGER" start 784 "y"
  [ "$(cat "$(LOG)")" = $'#seed\t1793381014\t1793834380\n1793834380\t783\n1793834400\t784' ]
}

@test "a fresh ledger (no jobs yet) gets no seed: the first logged start is the first job" {
  LEDGER_NOW=1800000000 bash "$LEDGER" start 1 "x"
  [ "$(cat "$(LOG)")" = $'1800000000\t1' ]
}

@test "stats: 24h count is starts in (now-86400, now]; the average is lifetime jobs over max(1, days since the first job); trend vs the 1-decimal average" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"lifetime_jobs":100,"running":[]}' > "$CCXP_LEDGER_FILE"
  local now=1800000000 d=86400
  # exact log (no seed): first start 10 days ago; 100 jobs / 10 days = 10.0 per day
  printf '%s\t1\n%s\t98\n%s\t99\n%s\t100\n' $((now - 10 * d)) $((now - d)) $((now - 3600)) $((now - 60)) > "$(LOG)"
  LEDGER_NOW=$now run bash "$LEDGER" stats --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '{approx, avg_approx, jobs_24h, avg_jobs_day, trend}' <<<"$output")" = '{"approx":false,"avg_approx":false,"jobs_24h":2,"avg_jobs_day":10,"trend":"down"}' ]
  # the start exactly 24 h ago is outside the window; a future-dated or malformed line is skipped
  printf '%s\t101\nnonsense\n%s\t102\n' $((now - 10)) $((now + 500)) >> "$(LOG)"
  echo '{"schema":3,"lifetime_jobs":102,"running":[]}' > "$CCXP_LEDGER_FILE"
  LEDGER_NOW=$now run bash "$LEDGER" stats --json
  [ "$(jq .jobs_24h <<<"$output")" -eq 3 ]
  [ "$(jq .trend <<<"$output")" = '"down"' ]
  # busy day: up
  printf '%s\t103\n%s\t104\n%s\t105\n%s\t106\n%s\t107\n%s\t108\n%s\t109\n%s\t110\n%s\t111\n%s\t112\n%s\t113\n' $(for k in $(seq 1 11); do echo $((now - 100 - k)); done) >> "$(LOG)"
  LEDGER_NOW=$now run bash "$LEDGER" stats --json
  [ "$(jq .trend <<<"$output")" = '"up"' ]
  # the plain form
  LEDGER_NOW=$now run bash "$LEDGER" stats
  [[ "$output" == "24h: 14 jobs started · lifetime "* ]]
}

@test "stats: equal at one decimal is flat; days are at least 1" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"lifetime_jobs":3,"running":[]}' > "$CCXP_LEDGER_FILE"
  local now=1800000000
  printf '%s\t1\n%s\t2\n%s\t3\n' $((now - 600)) $((now - 500)) $((now - 400)) > "$(LOG)"
  LEDGER_NOW=$now run bash "$LEDGER" stats --json
  [ "$(jq -c '{jobs_24h, lifetime_days, avg_jobs_day, trend}' <<<"$output")" = '{"jobs_24h":3,"lifetime_days":1,"avg_jobs_day":3,"trend":"flat"}' ]
}

@test "stats: a seeded log is approximate (avg estimated; the 24h count too while the log is under 24 h old)" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"lifetime_jobs":782,"running":[]}' > "$CCXP_LEDGER_FILE"
  local now=1800000000 d=86400
  printf '#seed\t%s\t%s\n%s\t783\n' $((now - 5 * d)) $((now - 3600)) $((now - 60)) > "$(LOG)"
  LEDGER_NOW=$now run bash "$LEDGER" stats --json
  [ "$(jq -c '{approx, avg_approx, jobs_24h, avg_jobs_day}' <<<"$output")" = '{"approx":true,"avg_approx":true,"jobs_24h":1,"avg_jobs_day":156.4}' ]
  # a day later the log covers the whole window: the count is exact, the average stays an estimate
  LEDGER_NOW=$((now + 2 * d)) run bash "$LEDGER" stats --json
  [ "$(jq -c '{approx, avg_approx}' <<<"$output")" = '{"approx":false,"avg_approx":true}' ]
}

@test "stats: no log yet on a ledger with jobs is an approximate zero; an empty ledger prints nothing; stats never writes" {
  LEDGER_NOW=1800000000 run bash "$LEDGER" stats --json
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"lifetime_jobs":50,"running":[]}' > "$CCXP_LEDGER_FILE"
  LEDGER_NOW=1800000000 run bash "$LEDGER" stats --json
  [ "$(jq -c '{approx, jobs_24h}' <<<"$output")" = '{"approx":true,"jobs_24h":0}' ]
  [ ! -e "$(LOG)" ]
}

@test "reply url-encodes a context path with spaces and non-ascii; decisions md header is a plain file:// url" {
  bash "$LEDGER" start 8 "job" --context "/c/a b/é%.md"
  run bash "$LEDGER" reply
  [[ "$output" == *$'\n  file:///c/a%20b/%C3%A9%25.md'* ]]
  bash "$LEDGER" decision add "d" --context "/ctx/x.md" >/dev/null
  run grep -c "^Decisions: file://" "$(dj | sed "s/\.json\$/.md/")"
  [ "$output" = "1" ]
}

# ---- context set (T20261114-307604): repoint the stored context of decisions, Next/Done, running and parked rows ----

cx_init() {
  export CCXP_CONTEXT_DIR="$BATS_TEST_TMPDIR/ctx"
  mkdir -p "$CCXP_CONTEXT_DIR"
  : > "$CCXP_CONTEXT_DIR/new.md"
}
# checksum of every file in the ledger dir (ledger, decisions, md views, archive, backups)
cx_snap() { find "$(dirname "$CCXP_LEDGER_FILE")" -type f | sort | xargs cat | cksum; }
cx_mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

@test "context set: repoints a Done row; prints id: path; no .bak file; mode 600; lock dir removed" {
  cx_init
  bash "$LEDGER" next add "q" --context /old/n1.md >/dev/null
  bash "$LEDGER" next done n1
  run bash "$LEDGER" context set n1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 0 ]
  [ "$output" = "n1: $CCXP_CONTEXT_DIR/new.md" ]
  [ "$(bash "$LEDGER" show | jq -r '.done[0].context')" = "$CCXP_CONTEXT_DIR/new.md" ]
  [ "$(cx_mode "$CCXP_LEDGER_FILE")" = "600" ]
  [ ! -d "$CCXP_LEDGER_FILE.lock" ]
  run bash -c 'ls "$(dirname "$CCXP_LEDGER_FILE")" | grep -c "\.bak-"'
  [ "$output" = "0" ]
}

@test "context set: repoints an active decision; show and the decisions md reflect it" {
  cx_init
  bash "$LEDGER" decision add "d" --context /old/d.md >/dev/null
  run bash "$LEDGER" context set d1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 0 ]
  [ "$output" = "d1: $CCXP_CONTEXT_DIR/new.md" ]
  run bash "$LEDGER" decision show d1
  [[ "$output" == *"context: $CCXP_CONTEXT_DIR/new.md"* ]]
  run grep -c "file://$CCXP_CONTEXT_DIR/new.md" "$(dj | sed "s/\.json\$/.md/")"
  [ "$output" = "1" ]
  [ "$(cx_mode "$(dj)")" = "600" ]
}

@test "context set: a retired decision can be repointed too" {
  cx_init
  bash "$LEDGER" decision add "d" --context /old/d.md >/dev/null
  bash "$LEDGER" decision retire d1 "gone" >/dev/null
  run bash "$LEDGER" context set d1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 0 ]
  run bash "$LEDGER" decision show d1
  [[ "$output" == *"context: $CCXP_CONTEXT_DIR/new.md"* ]]
}

@test "context set: open Next row (md re-rendered), running row and parked row" {
  cx_init
  bash "$LEDGER" next add "open" --context /old/n1.md >/dev/null
  bash "$LEDGER" start 7 "job" --context /old/r7.md
  bash "$LEDGER" park k3 --context /old/k3.md
  bash "$LEDGER" context set n1 "$CCXP_CONTEXT_DIR/new.md"
  bash "$LEDGER" context set r7 "$CCXP_CONTEXT_DIR/new.md"
  bash "$LEDGER" context set k3 "$CCXP_CONTEXT_DIR/new.md"
  run bash "$LEDGER" show
  [ "$(jq -r '.next[0].context, .running[0].context, .parked[0].context' <<<"$output" | sort -u)" = "$CCXP_CONTEXT_DIR/new.md" ]
  run grep -c "file://$CCXP_CONTEXT_DIR/new.md" "${CCXP_LEDGER_FILE%.json}.md"
  [ "$output" = "3" ]
}

@test "context set: legacy i<k> Done row; a ref present in both next and done updates both; ids are case-insensitive" {
  cx_init
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"lifetime_jobs":0,"running":[],"next":[{"ref":"n1","text":"again","context":"/old/b.md"}],
    "done":[{"ref":"i3","text":"legacy","context":"/old/i3.md"},{"ref":"n1","text":"first","context":"/old/a.md"}],
    "parked":[],"ref_counters":{"n":1,"s":0,"k":0}}' > "$CCXP_LEDGER_FILE"
  run bash "$LEDGER" context set I3 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 0 ]
  run bash "$LEDGER" context set N1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 0 ]
  [ "$output" = "n1: $CCXP_CONTEXT_DIR/new.md" ]
  run bash "$LEDGER" show
  [ "$(jq -r '[.next[].context, .done[].context] | unique | join(",")' <<<"$output")" = "$CCXP_CONTEXT_DIR/new.md" ]
  bash "$LEDGER" decision add "d" >/dev/null
  run bash "$LEDGER" context set D1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 0 ]
}

@test "context set: a bad path exits 2 and changes nothing (missing, relative, outside dir, ., .., //, symlink, escaping parent, sibling dir, long, control char)" {
  cx_init
  bash "$LEDGER" next add "q" --context /old/n1.md >/dev/null
  bash "$LEDGER" next done n1
  bash "$LEDGER" decision add "d" --context /old/d.md >/dev/null
  mkdir -p "$BATS_TEST_TMPDIR/out" "$BATS_TEST_TMPDIR/ctx-evil"
  : > "$BATS_TEST_TMPDIR/out/f.md"; : > "$BATS_TEST_TMPDIR/ctx-evil/f.md"
  ln -s "$CCXP_CONTEXT_DIR/new.md" "$CCXP_CONTEXT_DIR/ln.md"
  ln -s "$BATS_TEST_TMPDIR/out" "$CCXP_CONTEXT_DIR/escape"
  local c="$CCXP_CONTEXT_DIR" before bad
  before=$(cx_snap)
  for bad in "$c/missing.md" "rel/new.md" "$BATS_TEST_TMPDIR/out/f.md" "$c/./new.md" "$c/../ctx/new.md" "$c//new.md" \
             "$c/ln.md" "$c/escape/f.md" "$BATS_TEST_TMPDIR/ctx-evil/f.md" "$c/$(printf 'a%.0s' $(seq 1 520))" "$c/new"$'\t'".md" "$c" ""; do
    run bash "$LEDGER" context set n1 "$bad"
    [ "$status" -eq 2 ]
    run bash "$LEDGER" context set d1 "$bad"
    [ "$status" -eq 2 ]
  done
  [ "$(cx_snap)" = "$before" ]
}

@test "context set: a credential-looking path is refused" {
  cx_init
  local tok="ghp_$(printf 'a%.0s' $(seq 1 30))"
  : > "$CCXP_CONTEXT_DIR/$tok.md"
  bash "$LEDGER" next add "q" --context /old/n1.md >/dev/null
  run bash "$LEDGER" context set n1 "$CCXP_CONTEXT_DIR/$tok.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *credential* ]]
}

@test "context set: unknown ids exit 1 and bad id forms exit 2, nothing is written" {
  cx_init
  bash "$LEDGER" next add "q" --context /old/n1.md >/dev/null
  bash "$LEDGER" decision add "d" >/dev/null
  local before id; before=$(cx_snap)
  for id in n999 d999 r9 k9 i3; do
    run bash "$LEDGER" context set "$id" "$CCXP_CONTEXT_DIR/new.md"
    [ "$status" -eq 1 ]
  done
  for id in 5 s3 x1 n d "" n1x r-1; do
    run bash "$LEDGER" context set "$id" "$CCXP_CONTEXT_DIR/new.md"
    [ "$status" -eq 2 ]
  done
  run bash "$LEDGER" context set n1
  [ "$status" -eq 2 ]
  run bash "$LEDGER" context nope
  [ "$status" -eq 2 ]
  [ "$(cx_snap)" = "$before" ]
}

@test "context set: n<k> never touches a parked k<k> with the same number" {
  cx_init
  bash "$LEDGER" park k5 --context /old/k5.md
  run bash "$LEDGER" context set n5 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 1 ]
  [ "$(bash "$LEDGER" show | jq -r '.parked[0].context')" = "/old/k5.md" ]
}

@test "context set: an archived decision is refused with the archived message" {
  cx_init
  bash "$LEDGER" decision add "d" >/dev/null
  echo '{"schema":1,"decisions":[{"ref":"d7","text":"old"}]}' > "$(dj | sed 's/\.json$/-archive.json/')"
  local before; before=$(cx_snap)
  run bash "$LEDGER" context set d7 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *archived* ]]
  [ "$(cx_snap)" = "$before" ]
}

@test "context set: a malformed, unparseable or newer-schema file prints its own error, never 'no decision'" {
  cx_init
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":1,"counter":1,"decisions":[{"ref":"d1","text":""}]}' > "$(dj)"
  local before; before=$(cx_snap)
  run bash "$LEDGER" context set d1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *MALFORMED* ]]
  [ "$(cx_snap)" = "$before" ]
  echo 'not json' > "$(dj)"; before=$(cx_snap)
  run bash "$LEDGER" context set d1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not valid JSON"* ]]
  [[ "$output" != *"no decision"* ]]
  [ "$(cx_snap)" = "$before" ]
  echo '{"schema":2,"decisions":[{"ref":"d1","text":"x"}]}' > "$(dj)"; before=$(cx_snap)
  run bash "$LEDGER" context set d1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"newer schema"* ]]
  [ "$(cx_snap)" = "$before" ]
  unlink "$(dj)"
  echo '{"schema":5,"next":[{"ref":"n1","text":"x","context":"/old"}],"done":[]}' > "$CCXP_LEDGER_FILE"; before=$(cx_snap)
  run bash "$LEDGER" context set n1 "$CCXP_CONTEXT_DIR/new.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"newer schema"* ]]
  [ "$(cx_snap)" = "$before" ]
}

@test "context set: the context dir falls back to <profile>/ccxp-context" {
  local prof="$BATS_TEST_TMPDIR/profile"
  mkdir -p "$prof/ccxp-context"; : > "$prof/ccxp-context/new.md"
  bash "$LEDGER" next add "q" --context /old/n1.md >/dev/null
  run env -u CCXP_CONTEXT_DIR CLAUDE_CONFIG_DIR="$prof" bash "$LEDGER" context set n1 "$prof/ccxp-context/new.md"
  [ "$status" -eq 0 ]
  [ "$(CLAUDE_CONFIG_DIR="$prof" CCXP_PROFILE_DIR="$prof" bash "$LEDGER" show | jq -r '.next[0].context')" = "$prof/ccxp-context/new.md" ]
}

@test "context set: refuses when no context dir can be resolved (profile-dir.sh not found)" {
  local d="$BATS_TEST_TMPDIR/iso"
  mkdir -p "$d"
  cp "$LEDGER" "$d/ledger.sh"
  bash "$LEDGER" next add "q" --context /old/n1.md >/dev/null
  : > "$BATS_TEST_TMPDIR/new.md"
  run env -u CCXP_PROFILE_DIR -u CCXP_CONTEXT_DIR bash "$d/ledger.sh" context set n1 "$BATS_TEST_TMPDIR/new.md"
  [ "$status" -eq 2 ]
  [[ "$output" == *CCXP_CONTEXT_DIR* ]]
}

# --- task per job (T20261121-412600) ---

@test "task: start --task stores the id (upper-cased); a repeated start keeps it; bad ids and --task with --no-task are refused" {
  bash "$LEDGER" start 7 "job" --flags repo-changing --context /c/7.md
  bash "$LEDGER" start 7 "job" --task t20261121-412600
  bash "$LEDGER" start 7 "job again"
  [ "$(bash "$LEDGER" show | jq -r '.running[0] | [.task, .no_task, .flags] | join("|")')" = "T20261121-412600||repo-changing" ]
  run bash "$LEDGER" start 7 "job" --task nonsense
  [ "$status" -eq 2 ]
  run bash "$LEDGER" start 7 "job" --task T20261121-412600 --no-task "why"
  [ "$status" -eq 2 ]
  run bash "$LEDGER" start 7 "job" --task
  [ "$status" -ne 0 ]
}

@test "task: start --no-task stores the reason; it needs a value, rejects credentials, and --task replaces it" {
  bash "$LEDGER" start 8 "job" --flags repo-changing --no-task "machine state: disk cleanup"
  [ "$(bash "$LEDGER" show | jq -r '.running[0] | [.task, .no_task] | join("|")')" = "|machine state: disk cleanup" ]
  run bash "$LEDGER" start 8 "job" --no-task
  [ "$status" -ne 0 ]
  run bash "$LEDGER" start 8 "job" --no-task ""
  [ "$status" -ne 0 ]
  local fake; fake="ghp_$(printf 'A%.0s' {1..30})"
  run bash "$LEDGER" start 8 "job" --no-task "$fake"
  [ "$status" -eq 2 ]
  bash "$LEDGER" start 8 "job" --task T20261121-412600
  [ "$(bash "$LEDGER" show | jq -r '.running[0] | [.task, .no_task] | join("|")')" = "T20261121-412600|" ]
}

@test "task: check fails with NO-TASK for a repo-changing row with neither a task nor a reason, and passes once given" {
  bash "$LEDGER" start 9 "job" --flags repo-changing --context /c/9.md
  run bash "$LEDGER" check - <<<"r9 job"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NO-TASK r9"* ]]
  bash "$LEDGER" start 9 "job" --task T20261121-412600
  run bash "$LEDGER" check - <<<"r9 job"
  [ "$status" -eq 0 ]
  [[ "$output" != *"NO-TASK"* ]]
  bash "$LEDGER" start 10 "job" --flags repo-changing --context /c/10.md --no-task "read-only lookup"
  run bash "$LEDGER" check - <<<"$(printf 'r9 a\nr10 b')"
  [ "$status" -eq 0 ]
}

@test "task: reply shows (no task) on the Running row of an untasked repo-changing job, the reason for an exception, nothing otherwise" {
  bash "$LEDGER" start 11 "untasked" --flags repo-changing --context /c/11.md
  bash "$LEDGER" start 12 "excused" --flags repo-changing --context /c/12.md --no-task "machine state"
  bash "$LEDGER" start 13 "tasked" --flags repo-changing --context /c/13.md --task T20261121-412600
  bash "$LEDGER" start 14 "plain" --context /c/14.md
  run bash "$LEDGER" reply
  [[ "$output" == *"] untasked (no task)"* ]]
  [[ "$output" == *"] excused (no task: machine state)"* ]]
  [[ "$output" == *"] tasked"$'\n'* ]]
  [[ "$output" == *"] plain"$'\n'* ]]
  [ "$(grep -c "(no task" <<<"$output")" = "2" ]
  grep -Eq '^- r11 \[[0-9:-]*\] untasked \(no task\)$' "$(dirname "$CCXP_LEDGER_FILE")/ledger.md"
}

@test "task: finish warns on stderr for an untasked repo-changing job, still exits 0 and removes the row" {
  bash "$LEDGER" start 15 "untasked" --flags repo-changing
  run --separate-stderr bash "$LEDGER" finish 15
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"warning: r15 is a repo-changing job that ended without a task id"* ]]
  [ "$(bash "$LEDGER" show | jq '.running | length')" = "0" ]
}

@test "task: finish stays quiet for a tasked job, a declared exception and a job without the flag" {
  bash "$LEDGER" start 16 "a" --flags repo-changing --task T20261121-412600
  bash "$LEDGER" start 17 "b" --flags repo-changing --no-task "queue move"
  bash "$LEDGER" start 18 "c"
  for n in 16 17 18; do
    run --separate-stderr bash "$LEDGER" finish "$n"
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
  done
}

@test "task: backward compatible - rows and calls without the new flag or fields are never checked or marked" {
  bash "$LEDGER" start 19 "old style" --context /c/19.md --agent general-purpose/sonnet --flags autopilot
  run bash "$LEDGER" check - <<<"r19 old style"
  [ "$status" -eq 0 ]
  [[ "$output" != *"NO-TASK"* ]]
  run bash "$LEDGER" reply
  [[ "$output" != *"no task"* ]]
  # a ledger file written before the fields existed reads as empty task / no_task
  printf '%s' '{"schema":3,"lifetime_jobs":20,"running":[{"job":20,"title":"legacy","context":"/c/20.md","flags":"repo-changing","resumed":0,"started_at":"10:00"}],"next":[],"parked":[],"ref_counters":{"n":0,"s":0,"k":0}}' > "$CCXP_LEDGER_FILE"
  [ "$(bash "$LEDGER" show | jq -r '.running[0] | [.task, .no_task] | join("|")')" = "|" ]
  run bash "$LEDGER" check - <<<"r20 legacy"
  [ "$status" -eq 1 ]
  [[ "$output" == *"NO-TASK r20"* ]]
}

@test "task: --flags accepts repo-changing in a comma list; reconcile still prints the flags column" {
  bash "$LEDGER" start 21 "dead" --context /c/21.md --flags needs-confirmation,repo-changing
  run bash "$LEDGER" reconcile --alive ""
  IFS=$'\t' read -r job title ctx prompt started agent flags rest <<<"$output"
  [ "$job" = "21" ]; [ "$flags" = "needs-confirmation,repo-changing" ]
}

# ---- decision review (block after add/supersede, and the read-only `decision review`) ----

@test "decision add: ref stays alone on stdout; a related decision shows in the review block on stderr" {
  bash "$LEDGER" decision add "Squash merge is never used in the ccxp-skills repo" >/dev/null
  run --separate-stderr bash "$LEDGER" decision add "Always squash merge pull requests in ccxp-skills"
  [ "$status" -eq 0 ]
  [ "$output" = "d2" ]
  [[ "$stderr" == *"Review existing decisions"* ]]
  [[ "$stderr" == *"d1 [global] shares"* ]]
  [[ "$stderr" == *"squash"* ]]
  [ "$(tail -1 <<<"$stderr")" = 'Review these with the owner: retire stale ones, consolidate overlaps via `decision supersede`, and raise any contradiction before acting.' ]
}

@test "decision supersede prints the review block too, and never lists the superseded entry" {
  bash "$LEDGER" decision add "Deploy builds only from the release branch" >/dev/null
  bash "$LEDGER" decision add "Run the nightly job at midnight UTC" >/dev/null
  run --separate-stderr bash "$LEDGER" decision supersede d1 "Deploy builds only from the main branch"
  [ "$output" = "d3" ]
  [[ "$stderr" == *"Review existing decisions (new d3; 1 other active)"* ]]
  [[ "$stderr" != *"d1 ["* ]]
}

@test "decision add: no block when there are no other active decisions" {
  run --separate-stderr bash "$LEDGER" decision add "First and only"
  [ "$output" = "d1" ]; [ -z "$stderr" ]
  bash "$LEDGER" decision retire d1
  run --separate-stderr bash "$LEDGER" decision add "Second after retire"
  [ "$output" = "d2" ]; [ -z "$stderr" ]
}

@test "decision add: a gone context file is flagged as possibly stale" {
  touch "$BATS_TEST_TMPDIR/ctx.md"
  bash "$LEDGER" decision add "Keep the cache warm" --context "$BATS_TEST_TMPDIR/ctx.md" >/dev/null
  bash "$LEDGER" decision add "Other unrelated rule about logging" >/dev/null
  mv "$BATS_TEST_TMPDIR/ctx.md" "$BATS_TEST_TMPDIR/ctx-gone.md"
  run --separate-stderr bash "$LEDGER" decision add "Third unrelated rule about naming"
  [[ "$stderr" == *"possibly stale"* ]]
  [[ "$stderr" == *"d1: context file is gone"* ]]
  [[ "$stderr" != *"d2: context"* ]]
}

@test "decision review: past date next to a retire/once phrase and an old entry without a source are stale" {
  bash "$LEDGER" decision add "Retire this decision after 2020-01-02: freeze the schema" >/dev/null
  bash "$LEDGER" decision add "Plain old rule about widgets" >/dev/null
  jq '.decisions[1].added_at = "2020-01-01T00:00:00Z"' "$(dj)" > "$BATS_TEST_TMPDIR/t.json" && cp "$BATS_TEST_TMPDIR/t.json" "$(dj)"
  run bash "$LEDGER" decision review --json
  [ "$(jq -r '.stale | map(.ref) | join(",")' <<<"$output")" = "d1,d2" ]
  [[ "$(jq -r '.stale[0].reasons[0]' <<<"$output")" == *"date that has passed"* ]]
  [[ "$(jq -r '.stale[1].reasons[0]' <<<"$output")" == *"older than 90 days"* ]]
}

@test "decision add: opposite wording and a different number on overlapping decisions are flagged, never decided" {
  bash "$LEDGER" decision add "Never auto-merge dependency bump pull requests" >/dev/null
  run --separate-stderr bash "$LEDGER" decision add "Always auto-merge dependency bump pull requests"
  [ "$output" = "d2" ]
  [[ "$stderr" == *"possible contradiction: review d2 vs d1"* ]]
  bash "$LEDGER" decision add "Keep 5 retries for flaky network calls" >/dev/null
  run --separate-stderr bash "$LEDGER" decision add "Keep 10 retries for flaky network calls"
  [[ "$stderr" == *'possible contradiction: review d4 vs d3 (different number for "retries": 10 vs 5)'* ]]
  [ "$(bash "$LEDGER" decision list --json | jq 'length')" = "4" ]
}

@test "decision review --json: shape, scope filter, and unrelated decisions are not grouped" {
  bash "$LEDGER" decision add "Never squash merge in ccxp-skills" --scope repo:ccxp-skills >/dev/null
  bash "$LEDGER" decision add "Always squash merge in ccxp-skills" --scope repo:ccxp-skills >/dev/null
  bash "$LEDGER" decision add "Greet people politely" --scope repo:other >/dev/null
  run bash "$LEDGER" decision review --json
  [ "$status" -eq 0 ]
  [ "$(jq -c 'keys' <<<"$output")" = '["contradictions","groups","overlaps","stale"]' ]
  [ "$(jq -c '.groups | map(.refs)' <<<"$output")" = '[["d1","d2"]]' ]
  [ "$(jq -c '.contradictions | map([.a,.b])' <<<"$output")" = '[["d1","d2"]]' ]
  [ "$(jq -c '.overlaps[0] | keys' <<<"$output")" = '["a","b","score","shared"]' ]
  run bash "$LEDGER" decision review --scope repo:other --json
  [ "$(jq -c '[.groups, .overlaps, .stale, .contradictions]' <<<"$output")" = '[[],[],[],[]]' ]
  run bash "$LEDGER" decision review
  [ "$status" -eq 0 ]
  [[ "$output" == *"overlap groups:"* ]]
  [[ "$output" == *"possible contradiction: review d1 vs d2"* ]]
  [[ "$output" == *"Review these with the owner"* ]]
}

@test "decision review: overlapping decisions without any clash are still listed as related and grouped" {
  bash "$LEDGER" decision add "Run the nightly build on the shared runner pool" >/dev/null
  run --separate-stderr bash "$LEDGER" decision add "Nightly build artifacts go to the shared runner pool cache"
  [[ "$stderr" == *"d1 [global] shares"* ]]
  [[ "$stderr" != *"possible contradiction"* ]]
  run bash "$LEDGER" decision review --json
  [ "$(jq -c '.groups | map(.refs)' <<<"$output")" = '[["d1","d2"]]' ]
  [ "$(jq '.contradictions | length' <<<"$output")" = "0" ]
}

# ---- profile-relative stored paths (T20261207-101997, d82) ----

@test "paths under the profile dir are stored as \${CLAUDE_CONFIG_DIR}/... and survive a profile rename" {
  P="$BATS_TEST_TMPDIR/prof-a"; mkdir -p "$P/ccxp-context"
  export CLAUDE_CONFIG_DIR="$P" CCXP_PROFILE_DIR="$P" CCXP_LEDGER_FILE="$P/ccxp-ledger.json"
  bash "$LEDGER" start 5 "job" --context "$P/ccxp-context/a.md"
  bash "$LEDGER" start 6 "outside" --context /elsewhere/b.md
  bash "$LEDGER" next add "q" --context "$P/ccxp-context/n.md" >/dev/null
  bash "$LEDGER" park k3 --context "$P/ccxp-context/p.md"
  bash "$LEDGER" decision add "never hardcode profile paths" --context "$P/ccxp-context/d.md"
  [ "$(jq -r '.running[] | select(.job == 5) | .context' "$P/ccxp-ledger.json")" = '${CLAUDE_CONFIG_DIR}/ccxp-context/a.md' ]
  [ "$(jq -r '.running[] | select(.job == 6) | .context' "$P/ccxp-ledger.json")" = "/elsewhere/b.md" ]
  [ "$(jq -r '.next[0].context' "$P/ccxp-ledger.json")" = '${CLAUDE_CONFIG_DIR}/ccxp-context/n.md' ]
  [ "$(jq -r '.parked[0].context' "$P/ccxp-ledger.json")" = '${CLAUDE_CONFIG_DIR}/ccxp-context/p.md' ]
  ! grep -q "$P" "$P/ccxp-ledger.json"
  [ "$(jq -r '.decisions[0].context' "$P/ccxp-decisions.json")" = '${CLAUDE_CONFIG_DIR}/ccxp-context/d.md' ]
  # rename the profile dir: stored paths resolve to the new location
  Q="$BATS_TEST_TMPDIR/prof-b"; mv "$P" "$Q"
  export CLAUDE_CONFIG_DIR="$Q" CCXP_PROFILE_DIR="$Q" CCXP_LEDGER_FILE="$Q/ccxp-ledger.json"
  run bash "$LEDGER" show
  [ "$(jq -r '.running[] | select(.job == 5) | .context' <<<"$output")" = "$Q/ccxp-context/a.md" ]
  [ "$(jq -r '.running[] | select(.job == 6) | .context' <<<"$output")" = "/elsewhere/b.md" ]
  [ "$(jq -r '.parked[0].context' <<<"$output")" = "$Q/ccxp-context/p.md" ]
  run bash "$LEDGER" reply
  [[ "$output" == *"file://$Q/ccxp-context/a.md"* ]]
  [[ "$output" != *"prof-a"* ]]
  [ "$(bash "$LEDGER" decision list --json | jq -r '.[0].context')" = "$Q/ccxp-context/d.md" ]
}

@test "old absolute rows still read unchanged; a later write keeps them readable" {
  P="$BATS_TEST_TMPDIR/prof-c"; mkdir -p "$P"
  export CLAUDE_CONFIG_DIR="$P" CCXP_PROFILE_DIR="$P" CCXP_LEDGER_FILE="$P/ccxp-ledger.json"
  jq -n '{schema:4,lifetime_jobs:9,running:[{job:9,title:"old",context:"/retired/link/c.md",prompt:"",started_at:"10:00"}],next:[],parked:[],threads:[],aliases:{},ref_counters:{n:0,s:0,k:0}}' > "$CCXP_LEDGER_FILE"
  [ "$(bash "$LEDGER" show | jq -r '.running[0].context')" = "/retired/link/c.md" ]
  bash "$LEDGER" start 10 "new"
  [ "$(bash "$LEDGER" show | jq -r '.running[] | select(.job == 9) | .context')" = "/retired/link/c.md" ]
}

@test "decision archive keeps the stored \${CLAUDE_CONFIG_DIR} form for profile-dir contexts" {
  P="$BATS_TEST_TMPDIR/prof-d"; mkdir -p "$P"
  export CLAUDE_CONFIG_DIR="$P" CCXP_PROFILE_DIR="$P" CCXP_LEDGER_FILE="$P/ccxp-ledger.json"
  bash "$LEDGER" decision add "keep" >/dev/null
  jq --arg c "$P/c.md" '.decisions += [range(2; 206) | {ref: ("d" + tostring), text: "old", quote: "", scope: "global", context: $c, source: "",
        added_at: "2025-01-01T00:00:00Z", status: "retired", superseded_by: "", reason: "", closed_at: "2025-02-01T00:00:00Z"}] | .counter = 205' \
    "$P/ccxp-decisions.json" > "$P/big.json"
  cp "$P/big.json" "$P/ccxp-decisions.json"
  bash "$LEDGER" decision add "trigger" >/dev/null
  [ "$(jq -r '.decisions[0].context' "$P/ccxp-decisions-archive.json")" = '${CLAUDE_CONFIG_DIR}/c.md' ]
  run bash "$LEDGER" decision show d50
  [[ "$output" == *"(archived)"* && "$output" == *"context: $P/c.md"* ]]
}

# ---- move <ref> --to-ledger <path> (T20261207-248252) ----

mv_setup() {
  export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/a/ledger.json"; TGT="$BATS_TEST_TMPDIR/b/ledger.json"
  unset CCXP_DECISIONS_FILE
  tled() { CCXP_LEDGER_FILE="$TGT" bash "$LEDGER" "$@"; }
}

@test "move: a Next item is copied with a new ref in the target; the source row becomes a Done row with a pointer" {
  mv_setup
  bash "$LEDGER" next add "first" --context /ctx/x.md >/dev/null
  bash "$LEDGER" next add "ask the owner" --context /ctx/n2.md >/dev/null
  tled next add "already there" --context /ctx/t.md >/dev/null
  run bash "$LEDGER" move n2 --to-ledger "$TGT"
  [ "$status" -eq 0 ]; [[ "$output" == "n2 -> $TGT: n2" ]]
  [ "$(tled show | jq -c '.next | map({ref, text, context})')" = '[{"ref":"n1","text":"already there","context":"/ctx/t.md"},{"ref":"n2","text":"ask the owner","context":"/ctx/n2.md"}]' ]
  [ "$(bash "$LEDGER" show | jq -c '.next | map(.ref)')" = '["n1"]' ]
  # old ref still resolves (Done row) and says where it went
  [[ "$(bash "$LEDGER" show | jq -r '.done[] | select(.ref == "n2") | .text')" == "moved to $TGT as n2: ask the owner" ]]
  run bash "$LEDGER" context set n2 "$BATS_TEST_TMPDIR/none.md"
  [[ "$output" != *"no Next or Done row"* ]]
}

@test "move: an active decision is copied to the target's decisions file; the source is retired naming the new ref" {
  mv_setup
  bash "$LEDGER" decision add "use relative paths" --quote "owner words" --scope global --context /ctx/d.md >/dev/null
  CCXP_LEDGER_FILE="$TGT" bash "$LEDGER" decision add "target one" >/dev/null
  run bash "$LEDGER" move d1 --to-ledger "$TGT"
  [ "$status" -eq 0 ]; [[ "$output" == "d1 -> $TGT: d2" ]]
  [ -f "$BATS_TEST_TMPDIR/b/ccxp-decisions.json" ]
  [ "$(jq -c '.decisions[1] | {ref, text, quote, context, status}' "$BATS_TEST_TMPDIR/b/ccxp-decisions.json")" = '{"ref":"d2","text":"use relative paths","quote":"owner words","context":"/ctx/d.md","status":"active"}' ]
  run bash "$LEDGER" decision show d1
  [[ "$output" == *"retired"* && "$output" == *"moved to $TGT as d2"* ]]
  # a retired decision cannot be moved again
  run bash "$LEDGER" move d1 --to-ledger "$TGT"
  [ "$status" -eq 1 ]
}

@test "move: a thread is copied by slug, links come along, the source is closed and its alias still resolves" {
  mv_setup
  bash "$LEDGER" thread add topic --title "Topic" --question "which way?" --context /ctx/b.md --task T20261207-248252 >/dev/null
  bash "$LEDGER" thread alias n9 topic
  run bash "$LEDGER" move n9 --to-ledger "$TGT"
  [ "$status" -eq 0 ]
  [ "$(tled show | jq -c '.threads[] | {slug, title, state, question, briefing, tasks: .links.tasks}')" = '{"slug":"topic","title":"Topic","state":"waiting-on-you","question":"which way?","briefing":"/ctx/b.md","tasks":["T20261207-248252"]}' ]
  [ "$(bash "$LEDGER" show | jq -r '.threads[] | select(.slug == "topic") | .state')" = "closed" ]
  [[ "$(bash "$LEDGER" show | jq -r '.threads[0].title')" == "Topic [moved to $TGT]" ]]
  run bash "$LEDGER" thread show n9
  [ "$status" -eq 0 ]; [[ "$output" == *"moved to $TGT"* ]]
  # moving it again fails: the target already has the slug, the source stays as it was
  run bash "$LEDGER" move topic --to-ledger "$TGT"
  [ "$status" -eq 1 ]
}

@test "move: a failed target write leaves the source open and unchanged (all three kinds)" {
  mv_setup
  bash "$LEDGER" next add "stay" --context /ctx/x.md >/dev/null
  bash "$LEDGER" decision add "stay too" >/dev/null
  bash "$LEDGER" thread add keep --title "Keep" --context /ctx/k.md >/dev/null
  mkdir -p "$BATS_TEST_TMPDIR/b"; echo '{"schema":9}' > "$TGT"; chmod 400 "$TGT"
  mkdir -p "$BATS_TEST_TMPDIR/b/ccxp-decisions.json"   # a directory where the decisions file should be
  before=$(bash "$LEDGER" show | jq -S -c 'del(.updated_at)')
  for r in n1 d1 keep; do
    run bash "$LEDGER" move "$r" --to-ledger "$TGT"
    [ "$status" -eq 1 ]
  done
  [ "$(bash "$LEDGER" show | jq -S -c 'del(.updated_at)')" = "$before" ]
  [ "$(bash "$LEDGER" decision list --json | jq -r '.[0].status')" = "active" ]
}

@test "move: bad usage, unknown refs and the same ledger are refused" {
  mv_setup
  run bash "$LEDGER" move n1; [ "$status" -eq 2 ]
  run bash "$LEDGER" move --to-ledger "$TGT"; [ "$status" -eq 2 ]
  run bash "$LEDGER" move n1 --to-ledger "$CCXP_LEDGER_FILE"; [ "$status" -eq 2 ]
  run bash "$LEDGER" move n7 --to-ledger "$TGT"; [ "$status" -eq 1 ]
  run bash "$LEDGER" move d7 --to-ledger "$TGT"; [ "$status" -eq 1 ]
  run bash "$LEDGER" move nosuch --to-ledger "$TGT"; [ "$status" -eq 1 ]
}

@test "move: a decision is refused when the target ledger shares this decisions file" {
  mv_setup
  bash "$LEDGER" decision add "x" >/dev/null
  run bash "$LEDGER" move d1 --to-ledger "$BATS_TEST_TMPDIR/a/other.json"
  [ "$status" -eq 2 ]
  [ "$(bash "$LEDGER" decision list --json | jq 'length')" = "1" ]
}

# ---- lint-profile + _session/repo-profile.sh (T20261207-874095) ----

lp_setup() {
  P="$BATS_TEST_TMPDIR/home"; O="$BATS_TEST_TMPDIR/work"; mkdir -p "$P" "$O"
  export CLAUDE_CONFIG_DIR="$P" CCXP_PROFILE_DIR="$P" CCXP_LEDGER_FILE="$P/ccxp-ledger.json"
  RESOLVER="$REPO_ROOT/_session/repo-profile.sh"
  export CCXP_REPO_PROFILE_MAP="$BATS_TEST_TMPDIR/map.tsv"
  printf '# repo\tprofile\nmine-repo\t%s\nacme/work-repo\t%s/\n' "$P" "$O" > "$CCXP_REPO_PROFILE_MAP"
}

@test "lint-profile: flags a decision scoped to a repo of the other profile, names move as the repair" {
  lp_setup
  bash "$LEDGER" decision add "work only" --scope repo:work-repo >/dev/null
  run bash "$LEDGER" lint-profile
  [ "$status" -eq 0 ]
  RO=$(cd -P "$O" && pwd); RP=$(cd -P "$P" && pwd)   # the lint prints physical paths
  [ "$output" = "d1: scope repo:work-repo belongs to profile $RO (this one: $RP); repair: ledger.sh move d1 --to-ledger $RO/ccxp-ledger.json" ]
}

@test "lint-profile: a matching repo, a global scope, an unknown repo and a retired decision print nothing" {
  lp_setup
  bash "$LEDGER" decision add "mine" --scope repo:mine-repo >/dev/null
  bash "$LEDGER" decision add "global" >/dev/null
  bash "$LEDGER" decision add "unknown" --scope repo:no-such-repo >/dev/null
  bash "$LEDGER" decision add "retired" --scope repo:work-repo >/dev/null
  bash "$LEDGER" decision retire d4 gone >/dev/null
  run bash "$LEDGER" lint-profile
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "repo-profile.sh: map file first, then the nearest .envrc CLAUDE_CONFIG_DIR of the repo root; unresolvable exits 1" {
  lp_setup
  run bash "$RESOLVER" acme/work-repo; [ "$status" -eq 0 ]; [ "$output" = "$O" ]
  # .envrc route: a registered repo under a parent .envrc that sets the dir
  mkdir -p "$BATS_TEST_TMPDIR/ws/envrepo/.git" "$BATS_TEST_TMPDIR/ws/envrepo/dev/TODO"
  printf 'source_up_if_exists\nexport CLAUDE_CONFIG_DIR="%s"\n' "$O" > "$BATS_TEST_TMPDIR/ws/.envrc"
  bash "$REPO_ROOT/_repos/repos.sh" scan "$BATS_TEST_TMPDIR/ws" --depth 2 >/dev/null
  run bash "$RESOLVER" envrepo; [ "$status" -eq 0 ]; [ "$output" = "$O" ]
  run bash "$RESOLVER" nothing-here; [ "$status" -eq 1 ]; [ -z "$output" ]
  run bash "$RESOLVER"; [ "$status" -eq 2 ]
}

@test "repo-profile.sh: map without trailing newline, CRLF, owner mismatch, .envrc comment/quotes/\$HOME, relative value" {
  lp_setup
  printf 'last-repo\t%s' "$O" > "$CCXP_REPO_PROFILE_MAP"                      # no trailing newline
  run bash "$RESOLVER" last-repo; [ "$status" -eq 0 ]; [ "$output" = "$O" ]
  printf 'crlf-repo\t%s\r\n' "$O" > "$CCXP_REPO_PROFILE_MAP"
  run bash "$RESOLVER" crlf-repo; [ "$output" = "$O" ]
  printf 'z/work\t%s\n' "$O" > "$CCXP_REPO_PROFILE_MAP"
  run bash "$RESOLVER" acme/work; [ "$status" -eq 1 ]                          # different owner: no match
  run bash "$RESOLVER" work; [ "$status" -eq 0 ]                               # bare name matches
  printf 'rel\trelative/dir\n' > "$CCXP_REPO_PROFILE_MAP"
  run bash "$RESOLVER" rel; [ "$status" -eq 1 ]                                # not absolute
  mkdir -p "$BATS_TEST_TMPDIR/ws2/r1/.git" "$BATS_TEST_TMPDIR/ws2/r1/dev/TODO"
  printf 'export CLAUDE_CONFIG_DIR="$HOME/.p" # work profile\n' > "$BATS_TEST_TMPDIR/ws2/r1/.envrc"
  bash "$REPO_ROOT/_repos/repos.sh" scan "$BATS_TEST_TMPDIR/ws2" --depth 2 >/dev/null
  run env HOME="$BATS_TEST_TMPDIR/hh" bash "$RESOLVER" r1; [ "$status" -eq 0 ]; [ "$output" = "$BATS_TEST_TMPDIR/hh/.p" ]
}

@test "lint-profile: a map entry pointing at a directory that does not exist is skipped" {
  lp_setup
  printf 'ghost\t%s/nope\n' "$BATS_TEST_TMPDIR" > "$CCXP_REPO_PROFILE_MAP"
  bash "$LEDGER" decision add "x" --scope repo:ghost >/dev/null
  run bash "$LEDGER" lint-profile; [ "$status" -eq 0 ]; [ -z "$output" ]
}
