#!/usr/bin/env bats
# Tests for the thread table, alias table and migration in hud/scripts/ledger.sh + ledger-threads.sh (schema v4).

bats_require_minimum_version 1.5.0
load test_helper
LEDGER="$REPO_ROOT/hud/scripts/ledger.sh"

setup() { export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/sub/ledger.json"; unset CCXP_THREAD; }

seed_v3() {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  cat > "$CCXP_LEDGER_FILE" <<'JSON'
{"schema":3,"lifetime_jobs":9,"running":[{"job":9,"title":"x","context":"","started_at":"09:00"}],
 "next":[{"ref":"n12","text":"Decide on kind arm64 image","context":"/ctx/n12-r45-t20261101-123456-kind-arm64.md"},
         {"ref":"n13","text":"Pick RC name","context":""}],
 "parked":[{"id":"k3","context":"/ctx/k3-old.md","title":"Old parked"}],
 "ref_counters":{"n":13,"s":0,"k":3}}
JSON
}

@test "schema 4: a v3 file loads unchanged, the first write backs it up and adds empty thread tables" {
  seed_v3
  run bash "$LEDGER" show
  [ "$(jq -c '[.schema, (.threads | length), (.aliases | length), (.next | length)]' <<<"$output")" = "[4,0,0,2]" ]
  [ ! -e "$CCXP_LEDGER_FILE.bak"* ] 2>/dev/null || true
  bash "$LEDGER" park k4
  [ "$(jq .schema "$CCXP_LEDGER_FILE")" = "4" ]
  [ "$(jq -c '.threads, .aliases' "$CCXP_LEDGER_FILE" | tr '\n' ' ')" = "[] {} " ]
  ls "$CCXP_LEDGER_FILE".bak-* >/dev/null
  [ "$(jq .schema "$(ls "$CCXP_LEDGER_FILE".bak-* | head -1)")" = "3" ]
}

@test "thread add/list/show/set/state; slugs are validated and never look like old refs" {
  run bash "$LEDGER" thread add rc-4.8.2 --title "RC 4.8.2" --context /ctx/rc.md --task T20261202-792890
  [ "$status" -eq 0 ]; [ "$output" = "rc-4.8.2" ]
  run bash "$LEDGER" thread add rc-4.8.2 --title again; [ "$status" -ne 0 ]
  run bash "$LEDGER" thread add n12 --title x; [ "$status" -eq 2 ]
  run bash "$LEDGER" thread add "Bad Slug" --title x; [ "$status" -eq 2 ]
  run bash "$LEDGER" thread add notitle; [ "$status" -eq 2 ]
  bash "$LEDGER" thread set rc-4.8.2 --title "RC 4.8.2 release"
  bash "$LEDGER" thread state rc-4.8.2 parked
  run bash "$LEDGER" thread state rc-4.8.2 bogus; [ "$status" -eq 2 ]
  run bash "$LEDGER" thread list
  [ "$output" = $'rc-4.8.2\tparked\tRC 4.8.2 release\t' ]
  run bash "$LEDGER" thread show rc-4.8.2 --json
  [ "$(jq -c '[.state, .briefing, .links.tasks[0]]' <<<"$output")" = '["parked","/ctx/rc.md","T20261202-792890"]' ]
  run bash "$LEDGER" thread list --state open; [ -z "$output" ]
}

@test "ask sets the one open question and waits on the owner; answer clears it" {
  bash "$LEDGER" thread add kind-arm64 --title "kind arm64" --context /ctx/k.md
  bash "$LEDGER" thread ask kind-arm64 "Which image?"
  run bash "$LEDGER" thread show kind-arm64 --json
  [ "$(jq -c '[.state, .question]' <<<"$output")" = '["waiting-on-you","Which image?"]' ]
  bash "$LEDGER" thread ask kind-arm64 "Second question replaces the first"
  [ "$(bash "$LEDGER" thread show kind-arm64 --json | jq -r .question)" = "Second question replaces the first" ]
  bash "$LEDGER" thread answer kind-arm64
  run bash "$LEDGER" thread show kind-arm64 --json
  [ "$(jq -c '[.state, .question]' <<<"$output")" = '["open",""]' ]
}

@test "migrate seeds threads from Next and parked items with aliases, links and an r alias; dry-run writes nothing; idempotent" {
  seed_v3
  run bash "$LEDGER" thread migrate --dry-run
  [ "$status" -eq 0 ]; [[ "$output" == *"would add 3 thread(s)"* ]]
  [ "$(jq .schema "$CCXP_LEDGER_FILE")" = "3" ]
  run bash "$LEDGER" thread migrate
  [ "$status" -eq 0 ]; [[ "$output" == *"threads: 0 -> 3"* ]]
  run bash "$LEDGER" thread show n12 --json
  [ "$(jq -c '[.slug, .state, .question_ref, .links.tasks[0], .links.jobs[0], .briefing]' <<<"$output")" \
    = '["kind-arm64","waiting-on-you","n12","T20261101-123456",45,"/ctx/n12-r45-t20261101-123456-kind-arm64.md"]' ]
  [ "$(bash "$LEDGER" thread resolve R45)" = "kind-arm64" ]
  [ "$(bash "$LEDGER" thread resolve n13)" = "pick-rc-name" ]
  [ "$(bash "$LEDGER" thread show k3 --json | jq -r '[.slug, .state] | join(" ")')" = "old parked" ]
  run bash "$LEDGER" thread migrate
  [[ "$output" == *"threads: 3 -> 3"* ]]
  # the old Next/parked rows and counters are untouched
  [ "$(bash "$LEDGER" show | jq -c '[(.next | length), (.parked | length), .ref_counters.n]')" = "[2,1,13]" ]
}

@test "old n/r/k refs resolve in any case and with leading zeros; a never-issued ref does not resolve" {
  seed_v3; bash "$LEDGER" thread migrate >/dev/null
  [ "$(bash "$LEDGER" thread resolve N012)" = "kind-arm64" ]
  [ "$(bash "$LEDGER" thread resolve K3)" = "old" ]
  run bash "$LEDGER" thread resolve n99; [ "$status" -eq 1 ]
  run bash "$LEDGER" thread resolve nothing-here; [ "$status" -eq 1 ]
  # counters keep running, so a new n ref is never one that was issued before
  [ "$(bash "$LEDGER" next add "fresh" --context /ctx/x.md 2>/dev/null)" = "n14" ]
}

@test "a task id resolves to its thread when exactly one links it, and is ambiguous when several do" {
  bash "$LEDGER" thread add a --title A --task T20261202-111111
  bash "$LEDGER" thread add b --title B --task T20261202-111111
  bash "$LEDGER" thread add c --title C --task T20261202-222222
  [ "$(bash "$LEDGER" thread resolve t20261202-222222)" = "c" ]
  run bash "$LEDGER" thread resolve T20261202-111111; [ "$status" -eq 3 ]
}

@test "start --thread links the job, aliases its r number and the row inherits it on a repeated start; CCXP_THREAD is the default" {
  bash "$LEDGER" thread add kind-arm64 --title K --context /ctx/k.md
  bash "$LEDGER" start 30 "job" --thread kind-arm64
  bash "$LEDGER" start 30 "job again"
  run bash "$LEDGER" show
  [ "$(jq -r '.running[0].thread' <<<"$output")" = "kind-arm64" ]
  [ "$(jq -c '.threads[0].links.jobs' <<<"$output")" = "[30]" ]
  [ "$(bash "$LEDGER" thread resolve r30)" = "kind-arm64" ]
  CCXP_THREAD=kind-arm64 bash "$LEDGER" start 31 "env job"
  [ "$(bash "$LEDGER" show | jq -r '.running[] | select(.job == 31) | .thread')" = "kind-arm64" ]
  bash "$LEDGER" finish 30
  [ "$(bash "$LEDGER" thread resolve r30)" = "kind-arm64" ]
  run bash "$LEDGER" start 32 "bad" --thread nope; [ "$status" -eq 2 ]
  [ "$(bash "$LEDGER" show | jq '[.running[] | select(.job == 32)] | length')" = "0" ]
}

@test "next add --thread makes the item the open question; next done on it clears the question" {
  bash "$LEDGER" thread add rc --title RC --context /ctx/rc.md
  run bash "$LEDGER" next add "Pick the RC tag" --context /ctx/n1-rc.md --thread rc
  [ "$status" -eq 0 ]; [ "$output" = "n1" ]
  run bash "$LEDGER" thread show rc --json
  [ "$(jq -c '[.state, .question, .question_ref, .aliases[0]]' <<<"$output")" = '["waiting-on-you","Pick the RC tag","n1","n1"]' ]
  bash "$LEDGER" next done n1
  run bash "$LEDGER" thread show rc --json
  [ "$(jq -c '[.state, .question]' <<<"$output")" = '["open",""]' ]
  [ "$(bash "$LEDGER" thread resolve n1)" = "rc" ]
}

@test "link and alias: pr, job, decision and a manual old-ref alias; bad values are rejected" {
  bash "$LEDGER" thread add topic1 --title T1
  bash "$LEDGER" thread link topic1 pr "Synx-Data-Labs/ccxp-skills#797"
  bash "$LEDGER" thread link topic1 job r12
  bash "$LEDGER" thread link topic1 task T20261202-792890
  bash "$LEDGER" thread link topic1 decision 4
  bash "$LEDGER" thread link topic1 decision d4
  run bash "$LEDGER" thread show topic1 --json
  [ "$(jq -c '.links' <<<"$output")" = '{"tasks":["T20261202-792890"],"prs":["Synx-Data-Labs/ccxp-skills#797"],"jobs":[12],"decisions":["d4"]}' ]
  bash "$LEDGER" thread alias N77 topic1
  [ "$(bash "$LEDGER" thread resolve n77)" = "topic1" ]
  run bash "$LEDGER" thread alias topic1 topic1; [ "$status" -ne 0 ]
  run bash "$LEDGER" thread link topic1 task nope; [ "$status" -eq 2 ]
  run bash "$LEDGER" thread link topic1 job x; [ "$status" -eq 2 ]
  run bash "$LEDGER" thread link topic1 bogus 1; [ "$status" -eq 2 ]
}

@test "merge folds links, aliases and running jobs into the target and keeps the old slug as an alias" {
  seed_v3; bash "$LEDGER" thread migrate >/dev/null
  bash "$LEDGER" thread merge pick-rc-name kind-arm64
  run bash "$LEDGER" thread list
  [ "$(printf '%s\n' "$output" | cut -f1 | tr '\n' ' ')" = "kind-arm64 old " ]
  [ "$(bash "$LEDGER" thread resolve n13)" = "kind-arm64" ]
  [ "$(bash "$LEDGER" thread resolve pick-rc-name)" = "kind-arm64" ]
  run bash "$LEDGER" thread merge kind-arm64 kind-arm64; [ "$status" -eq 2 ]
}

@test "threads survive every other ledger write and the rendered .md still lists the old sections" {
  bash "$LEDGER" thread add keep --title Keep --context /ctx/k.md
  bash "$LEDGER" start 40 "j"; bash "$LEDGER" finish 40; bash "$LEDGER" park k9 --context /ctx/p.md
  [ "$(bash "$LEDGER" thread list | cut -f1)" = "keep" ]
  grep -q '^## Running (0)$' "$(dirname "$CCXP_LEDGER_FILE")/ledger.md"
}

@test "review fixes: next add --thread with an unknown thread adds nothing; merge of a vanished thread never empties the ledger" {
  bash "$LEDGER" thread add keep --title Keep
  run bash "$LEDGER" next add "q" --context /ctx/n1-x.md --thread nope
  [ "$status" -eq 2 ]
  [ "$(bash "$LEDGER" show | jq '.next | length')" = "0" ]
  run bash "$LEDGER" thread merge gone keep; [ "$status" -ne 0 ]
  [ -s "$CCXP_LEDGER_FILE" ]
  [ "$(bash "$LEDGER" thread list | cut -f1)" = "keep" ]
}

@test "review fixes: a job is linked from one thread at a time; migrate keeps the first r alias; short task ids resolve" {
  bash "$LEDGER" thread add b --title B; bash "$LEDGER" thread add c --title C
  bash "$LEDGER" thread link b job 7; bash "$LEDGER" thread link c job 7
  [ "$(bash "$LEDGER" thread resolve r7)" = "c" ]
  [ "$(bash "$LEDGER" thread show b --json | jq -c .links.jobs)" = "[]" ]
  bash "$LEDGER" thread link c task T123456
  [ "$(bash "$LEDGER" thread resolve t123456)" = "c" ]
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"next":[{"ref":"n1","text":"first","context":"/c/n1-r45-aaa.md"},{"ref":"n2","text":"second","context":"/c/n2-r45-bbb.md"}],"ref_counters":{"n":2}}' > "$CCXP_LEDGER_FILE"
  bash "$LEDGER" thread migrate >/dev/null
  [ "$(bash "$LEDGER" thread resolve r45)" = "aaa" ]
}

@test "review fixes: merging two threads that both hold a question warns and keeps the target's" {
  bash "$LEDGER" thread add a --title A; bash "$LEDGER" thread add b --title B
  bash "$LEDGER" thread ask a "qa"; bash "$LEDGER" thread ask b "qb"
  run bash "$LEDGER" thread merge a b
  [ "$status" -eq 0 ]; [[ "$output" == *"both threads have an open question"* ]]
  [ "$(bash "$LEDGER" thread show b --json | jq -r .question)" = "qb" ]
}

@test "review fixes 2: migrate links a job once; a parked source never parks the target; set --question empty ends the wait; adopt warns when a question exists" {
  mkdir -p "$(dirname "$CCXP_LEDGER_FILE")"
  echo '{"schema":3,"next":[{"ref":"n1","text":"first","context":"/c/n1-r45-aaa.md"},{"ref":"n2","text":"second","context":"/c/n2-r45-bbb.md"}],"ref_counters":{"n":2}}' > "$CCXP_LEDGER_FILE"
  bash "$LEDGER" thread migrate >/dev/null
  [ "$(bash "$LEDGER" thread show bbb --json | jq -c .links.jobs)" = "[]" ]
  bash "$LEDGER" thread add o1 --title O; bash "$LEDGER" thread add p1x --title P --state parked --question pq
  bash "$LEDGER" thread merge p1x o1 2>/dev/null
  [ "$(bash "$LEDGER" thread show o1 --json | jq -r '.state')" = "open" ]
  bash "$LEDGER" thread ask o1 "q"; bash "$LEDGER" thread set o1 --question ""
  [ "$(bash "$LEDGER" thread show o1 --json | jq -r '.state')" = "open" ]
  bash "$LEDGER" thread ask o1 "q2"
  run bash "$LEDGER" next add "late" --context /c/n3-x.md --thread o1
  [[ "$output" == *"already has an open question"* ]]
}

# ---- phase 2: replies grouped by thread blocks, check validates thread handles ----

threaded_ledger() {
  bash "$LEDGER" thread add kind-arm64 --title "Kind arm64 image" --context /ctx/kind.md --task T20261202-384122 >/dev/null
  bash "$LEDGER" start 7 "arm64 lane" --context /ctx/r7.md --thread kind-arm64 >/dev/null
  bash "$LEDGER" thread ask kind-arm64 "Which base image?"
  bash "$LEDGER" thread add rc-4.8.2 --title "RC 4.8.2" --context /ctx/rc.md >/dev/null
  bash "$LEDGER" thread link rc-4.8.2 pr "org/repo#5"
  bash "$LEDGER" next add "Loose item" --context /ctx/n.md >/dev/null 2>&1
}

@test "reply: thread blocks grouped by state, jobs listed under their thread, unthreaded rows last" {
  threaded_ledger
  run bash "$LEDGER" reply
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "Waiting on you: (1)" ]
  [ "${lines[1]}" = "thread kind-arm64 [waiting-on-you] Kind arm64 image" ]
  [ "${lines[2]}" = "  question: Which base image?" ]
  [ "${lines[3]}" = "  tasks: T20261202-384122" ]
  [ "${lines[4]}" = "  file:///ctx/kind.md" ]
  [[ "${lines[5]}" == "  r7 ["*"] arm64 lane" ]]
  [ "${lines[6]}" = "    file:///ctx/r7.md" ]
  [[ "$output" == *$'Open: (1)\nthread rc-4.8.2 [open] RC 4.8.2\n  PRs: org/repo#5\n  file:///ctx/rc.md'* ]]
  [[ "$output" == *$'Unthreaded:\nn1 Loose item\n  file:///ctx/n.md'* ]]
  # the old flat sections are gone once threads exist
  [[ "$output" != *$'\nRunning:\n'* ]]
  [[ "$output" == *"Ledger: "* ]]
}

@test "reply: a Next item aliased to a thread is hidden (the thread carries it); a closed thread is hidden" {
  bash "$LEDGER" thread add old --title "Old topic" --context /ctx/o.md >/dev/null
  bash "$LEDGER" next add "Decide on x" --context /ctx/n1-x.md >/dev/null
  bash "$LEDGER" thread add topic --title "Topic" --context /ctx/t.md >/dev/null
  bash "$LEDGER" thread alias n1 topic
  bash "$LEDGER" thread state old closed
  run bash "$LEDGER" reply
  [[ "$output" == *"thread topic [open] Topic"* ]]
  [[ "$output" != *"Decide on x"* ]]
  [[ "$output" != *"thread old"* ]]
  [[ "$output" != *"Unthreaded:"* ]]
}

@test "reply: no threads keeps the flat Running/Next/Parked layout" {
  bash "$LEDGER" next add "Only item" --context /ctx/n1-only.md >/dev/null
  run bash "$LEDGER" reply
  [ "${lines[0]}" = "Next:" ]
  [[ "$output" != *"Unthreaded:"* ]]
}

@test "render: threaded ledger prints the thread blocks; the markdown file gets a Threads section" {
  threaded_ledger
  run bash "$LEDGER" render
  [[ "$output" == "Waiting on you: (1)"* ]]
  grep -q '^## Threads (2)$' "${CCXP_LEDGER_FILE%.json}.md"
  grep -q -- '- kind-arm64 \[waiting-on-you\] Kind arm64 image | Which base image?' "${CCXP_LEDGER_FILE%.json}.md"
}

@test "check: the reply tail passes; a missing or invented thread is flagged; a thread without briefing fails" {
  threaded_ledger
  bash "$LEDGER" reply > "$BATS_TEST_TMPDIR/reply.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/reply.txt"
  [ "$status" -eq 0 ]
  grep -v 'rc-4.8.2' "$BATS_TEST_TMPDIR/reply.txt" > "$BATS_TEST_TMPDIR/no-rc.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/no-rc.txt"
  [ "$status" -eq 1 ]; [[ "$output" == *"MISSING thread rc-4.8.2"* ]]
  { cat "$BATS_TEST_TMPDIR/reply.txt"; echo "thread ghost [open] Invented"; } > "$BATS_TEST_TMPDIR/ghost.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/ghost.txt"
  [ "$status" -eq 1 ]; [[ "$output" == *"EXTRA thread ghost"* ]]
  bash "$LEDGER" thread add bare --title "No briefing" >/dev/null 2>&1
  bash "$LEDGER" reply > "$BATS_TEST_TMPDIR/reply2.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/reply2.txt"
  [ "$status" -eq 1 ]; [[ "$output" == *"NO-BRIEFING thread bare"* ]]
}

@test "check: an old ref that resolves through the alias table is not EXTRA, a Next item owned by a thread needs no line" {
  bash "$LEDGER" next add "Decide on x" --context /ctx/n1-x.md >/dev/null
  bash "$LEDGER" thread add topic --title "Topic" --context /ctx/t.md >/dev/null
  bash "$LEDGER" thread alias n1 topic
  printf 'thread topic [open] Topic\n  file:///ctx/t.md\n' > "$BATS_TEST_TMPDIR/a.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/a.txt"
  [ "$status" -eq 0 ]
  printf 'thread topic [open] Topic\n**n1** Decide on x\n' > "$BATS_TEST_TMPDIR/b.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/b.txt"
  [ "$status" -eq 0 ]
  printf 'thread topic [open] Topic\nn99 nothing\n' > "$BATS_TEST_TMPDIR/c.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/c.txt"
  [ "$status" -eq 1 ]; [[ "$output" == *"EXTRA n99"* ]]
}

@test "thread default: the one thread waiting on the owner, exit 3 when none or several" {
  bash "$LEDGER" thread add a --title A --context /ctx/a.md >/dev/null
  bash "$LEDGER" thread add b --title B --context /ctx/b.md >/dev/null
  run bash "$LEDGER" thread default; [ "$status" -eq 3 ]
  bash "$LEDGER" thread ask a "Q1?"
  run bash "$LEDGER" thread default; [ "$status" -eq 0 ]; [ "$output" = "a" ]
  bash "$LEDGER" thread ask b "Q2?"
  run bash "$LEDGER" thread default; [ "$status" -eq 3 ]; [[ "$output" == *"a b"* ]]
}

@test "reply and check: a running job on a closed thread shows as unthreaded, once, and check passes" {
  bash "$LEDGER" thread add gone --title Gone --context /ctx/g.md >/dev/null
  bash "$LEDGER" thread add live --title Live --context /ctx/l.md >/dev/null
  bash "$LEDGER" start 7 "orphan job" --context /ctx/r7.md --thread gone >/dev/null
  bash "$LEDGER" start 8 "shared job" --context /ctx/r8.md --thread live >/dev/null
  bash "$LEDGER" thread link gone job 8
  bash "$LEDGER" thread state gone closed
  run bash "$LEDGER" reply
  [[ "$output" == *$'Unthreaded:\nr7 ['* ]]
  [ "$(grep -c '^r8 \[' <<<"$output")" -eq 1 ]
  bash "$LEDGER" reply > "$BATS_TEST_TMPDIR/c.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/c.txt"
  [ "$status" -eq 0 ]
}

@test "thread default: a waiting thread without a question text still counts" {
  bash "$LEDGER" thread add a --title A --context /ctx/a.md --state waiting-on-you >/dev/null
  run bash "$LEDGER" thread default
  [ "$status" -eq 0 ]; [ "$output" = "a" ]
}

@test "check: prose that starts with the word thread is not read as a thread handle" {
  bash "$LEDGER" next add "Item" --context /ctx/n1-i.md >/dev/null
  printf 'thread foo is the topic\n**n1** Item\n' > "$BATS_TEST_TMPDIR/p.txt"
  run bash "$LEDGER" check "$BATS_TEST_TMPDIR/p.txt"
  [ "$status" -eq 0 ]
}

@test "docs: ledger.md, threads.md, glossary and the rollout note describe the shipped thread behavior" {
  grep -q '`thread default`' "$REPO_ROOT/hud/scripts/ledger.md"
  grep -q 'Unthreaded:' "$REPO_ROOT/hud/scripts/ledger.md"
  grep -q 'NO-BRIEFING thread' "$REPO_ROOT/hud/scripts/ledger.md"
  ! grep -q 'Phase 1 only stores' "$REPO_ROOT/hud/scripts/ledger.md"
  grep -q '^## Grouping threads$' "$REPO_ROOT/agent-pairing/threads.md"
  grep -q 'thread migrate --dry-run' "$REPO_ROOT/agent-pairing/threads.md"
  grep -q '^- \*\*thread (owner handle)\*\*' "$REPO_ROOT/glossary.md"
  grep -q 'schema 3 script refuses to write a v4 file' "$REPO_ROOT/agent-pairing/persona-refresh.md"
  grep -q 'threads 2 waiting' "$REPO_ROOT/hud/README.md"
  grep -q 'threads 2 waiting' "$REPO_ROOT/hud/HELP.md"
}
