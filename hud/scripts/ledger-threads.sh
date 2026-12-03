#!/usr/bin/env bash
# Thread handles for the job ledger (sourced by ledger.sh; schema v4).
#
# A thread is the owner-facing unit of discussion: a slug (kind-arm64, rc-4.8.2) with a title, a state
# (open | waiting-on-you | parked | closed), at most one open question, links to tasks / PRs / jobs / decisions,
# and a briefing file. Old refs (n<k>, r<n>, k<n>) keep working: they resolve to a thread through the ledger's
# alias table, and the old counters keep running so a ref is never issued twice.
#
#   ledger.sh thread add <slug> --title <t> [--question <q>] [--state <s>] [--context <abs path>] [--task T<id>]
#   ledger.sh thread set <handle> [--title t] [--question q] [--state s] [--context p]
#   ledger.sh thread ask <handle> <question>      set the one open question, state waiting-on-you
#   ledger.sh thread answer <handle>              clear the question, state open
#   ledger.sh thread state <handle> <open|waiting-on-you|parked|closed>
#   ledger.sh thread link <handle> task|pr|job|decision <value>
#   ledger.sh thread alias <old ref> <handle>     make an old n/r/k ref (or any lower-case name) resolve to the thread
#   ledger.sh thread merge <from> <into>          fold one thread into another (links, aliases, jobs move; <from> stays as an alias)
#   ledger.sh thread resolve <handle>             print the slug; exit 1 unknown, 3 ambiguous (a T id linked from several threads)
#   ledger.sh thread default                      print the one thread waiting on you (the target of a reply with no prefix); exit 3 when none or several
#   ledger.sh thread list [--json] [--state s]    TSV: slug, state, title, question
#   ledger.sh thread show <handle> [--json]
#   ledger.sh thread migrate [--dry-run]          seed threads from existing Next and parked items (idempotent; Done items are history)
# <handle> = a slug, an old ref (n12, r45, k3, any case), or a task id linked from exactly one thread.
# Titles and paths only, NEVER secrets.

THREAD_STATES="open waiting-on-you parked closed"

# jq defs shared by reply/render when the ledger has threads: a thread block per open, waiting or parked thread (closed ones are
# hidden), its running jobs as indented r<n> rows, then an "Unthreaded:" group for rows that no thread owns. A Next or parked item
# whose old ref has an alias is owned by that thread (it is the thread's question, or folded into it). Callers pass the normalized ledger as $L.
# shellcheck disable=SC2034 # used by ledger.sh (reply)
LEDGER_JQ_THREADS='
  def enc: split("/") | map(@uri) | join("/");
  def hm: if .started_at != "" then .started_at else "--:--" end;
  def ctxn($ind): if .context != "" then "\n" + $ind + "file://" + (.context | enc) else "\n" + $ind + "context: MISSING" end;
  def jowner($L): . as $j | (if $j.thread != "" and any($L.threads[]; .slug == $j.thread and .state != "closed") then $j.thread
      else (first($L.threads[] | select(.state != "closed" and ((.links.jobs | index($j.job)) != null)) | .slug) // "") end);
  def tjobs($L; $t): [$L.running[] | select(jowner($L) == $t.slug)];
  def jobthreaded($L): jowner($L) != "";
  def tblock($L): . as $t
    | "thread \(.slug) [\(.state)] \(.title)"
    + (if .question != "" then "\n  question: \(.question)" else "" end)
    + (if (.links.tasks | length) > 0 then "\n  tasks: \(.links.tasks | join(" "))" else "" end)
    + (if (.links.prs | length) > 0 then "\n  PRs: \(.links.prs | join(" "))" else "" end)
    + (if .briefing != "" then "\n  file://" + (.briefing | enc) else "\n  briefing: MISSING" end)
    + ([tjobs($L; $t)[] | "\n  r\(.job) [\(hm)] \(.title)\(tasknote)" + ctxn("    ")] | join(""));
  def tgroup($L; $name; $st): [$L.threads[] | select(.state == $st)] | (if $st == "waiting-on-you" then sort_by(.question_at) else . end)
    | if length == 0 then empty else $name + " (\(length))\n" + (map(tblock($L)) | join("\n")) + "\n" end;
  def unthreaded($L): ([$L.running[] | select(jobthreaded($L) | not) | "r\(.job) [\(hm)] \(.title)\(tasknote)" + ctxn("  ")]
      + [$L.next[] | select(.ref as $r | $L.aliases[$r] == null) | "\(.ref) \(.text)" + ctxn("  ")]
      + [$L.parked[] | select(.id as $r | $L.aliases[$r] == null) | .id + (if .title then " " + .title else "" end) + ctxn("  ")])
    | if length == 0 then empty else "Unthreaded:\n" + join("\n") + "\n" end;
'

# A slug: lower-case, digits, dot, dash, underscore; starts alphanumeric; at most 40 chars; never looks like an old ref or a task id.
thread-slug-ok() {
  [[ "${1:-}" =~ ^[a-z0-9][a-z0-9._-]{0,39}$ ]] || { echo "ledger: thread slug must match [a-z0-9][a-z0-9._-]{0,39}: ${1:-}" >&2; return 2; }
  [[ ! "$1" =~ ^[nrksdt][0-9]+$ && ! "$1" =~ ^t[0-9]{8}- ]] || { echo "ledger: thread slug must not look like an old ref or a task id: $1" >&2; return 2; }
}

thread-state-ok() {
  case " $THREAD_STATES " in *" ${1:-} "*) return 0 ;; esac
  echo "ledger: thread state must be one of: $THREAD_STATES (got: ${1:-})" >&2; return 2
}

# $1 handle -> prints the slug. Exit 1 unknown, 3 ambiguous task id.
thread-resolve() {
  local h; h=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
  [[ -n "$h" ]] || return 1
  ledger-read | jq -r --arg h "$h" '
    def norm: if test("^[nrkd][0-9]+$") then .[0:1] + (.[1:] | tonumber | tostring) else . end;
    ($h | norm) as $k
    | if (.threads | map(.slug) | index($h)) != null then $h
      elif (.aliases[$k] as $t | $t != null and (.threads | map(.slug) | index($t)) != null) then .aliases[$k]
      elif ($h | test("^t([0-9]{8}-[0-9]{6}|[0-9]{1,6})$")) then
        ([.threads[] | select(.links.tasks | index($h | ascii_upcase)) | .slug]) as $m
        | if ($m | length) == 1 then $m[0] elif ($m | length) > 1 then "AMBIGUOUS" else empty end
      else empty end' 2>/dev/null | {
        read -r out || exit 1
        [[ "$out" == AMBIGUOUS ]] && exit 3
        printf '%s' "$out"
      }
}

# Parse thread flags into TH_* variables; positional words land in POS.
thread-args() {
  POS=(); TH_TITLE=""; TH_Q=""; TH_STATE=""; TH_CTX=""; TH_TASK=""; TH_JSON=false; TH_DRY=false
  TH_HAVE_TITLE=false; TH_HAVE_Q=false; TH_HAVE_STATE=false; TH_HAVE_CTX=false
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --title) [[ $# -ge 2 ]] || { echo "ledger: --title needs a value" >&2; return 2; }
        TH_TITLE=$(ledger-clip "$2" 120); TH_HAVE_TITLE=true; shift 2 ;;
      --question) [[ $# -ge 2 ]] || { echo "ledger: --question needs a value" >&2; return 2; }
        TH_Q=$(ledger-text "$2"); TH_HAVE_Q=true; shift 2 ;;
      --state) [[ $# -ge 2 ]] || { echo "ledger: --state needs a value" >&2; return 2; }
        thread-state-ok "$2" || return 2; TH_STATE="$2"; TH_HAVE_STATE=true; shift 2 ;;
      --context) [[ $# -ge 2 ]] || { echo "ledger: --context needs a path" >&2; return 2; }
        TH_CTX=$(ledger-ctx "$2") || return 2; TH_HAVE_CTX=true; shift 2 ;;
      --task) [[ $# -ge 2 && "$2" =~ ^[Tt]([0-9]{8}-[0-9]{6}|[0-9]{1,6})$ ]] || { echo "ledger: --task must look like T20261121-412600: ${2:-}" >&2; return 2; }
        TH_TASK="T${2:1}"; shift 2 ;;
      --json) TH_JSON=true; shift ;;
      --dry-run) TH_DRY=true; shift ;;
      *) POS+=("$1"); shift ;;
    esac
  done
}

# $1 slug-or-ref, $2 next ref (n<k>): make the Next item the thread's open question and alias n<k> to the thread.
thread-adopt-next() {
  local th; th=$(thread-resolve "$1") || { echo "ledger: unknown thread: $1" >&2; return 2; }
  ledger-read | jq -e --arg s "$th" '.threads[] | select(.slug == $s and .question != "")' >/dev/null 2>&1 \
    && echo "ledger: warning: thread $th already has an open question; $2 is aliased to it but is not the question (answer the thread first)" >&2
  ledger-update '(.next | map(select(.ref == $r)) | .[0]) as $it
    | .aliases[$r] = $s
    | .threads |= map(if .slug == $s then
        (if .question == "" and $it != null then .question = $it.text | .question_ref = $r | .question_at = $now
           | .state = (if .state == "closed" or .state == "parked" then .state else "waiting-on-you" end) else . end)
        | .updated_at = $now else . end)' --arg r "$2" --arg s "$th"
}

# Migration: one thread per Next item (state waiting-on-you, the item is its open question, alias n<k>) and per parked item
# (state parked, alias k<n>); a job number or task id in the context file name becomes a link and an r alias. Idempotent:
# an item whose old ref already has an alias is skipped. Done items are history and get no thread.
THREAD_MIGRATE_JQ=$(cat <<'JQ'
def slugify: ascii_downcase | gsub("[^a-z0-9]+"; "-") | sub("^-+"; "") | sub("-+$"; "");
def clip: .[0:40] | sub("-+$"; "");
def base: (.context | split("/") | last // "" | sub("\\.md$"; ""));
def parts: (base | capture("^(?:[nk][0-9]+-)?(?:[rj](?<r>[0-9]+)-)?(?:[tT](?<t>[0-9]{8}-[0-9]{6})-)?(?<rest>.*)$"))
  | .rest |= sub("-[tT][0-9]{8}-[0-9]{6}$"; "");
def cand($rest; $text): ($rest | slugify | clip) as $c
  | (if ($c | length) >= 3 and ($c | test("^[nrksdt][0-9]+$") | not) then $c
     else ($text | slugify | split("-") | .[0:5] | join("-") | clip) end)
  | if length == 0 or test("^[nrksdt][0-9]+$") then "thread" else . end;
def uniq($taken): . as $s | if ($taken | index($s)) == null then $s
  else first(range(2; 10000) | ($s[0:36] | sub("-+$"; "")) + "-" + tostring | select(($taken | index(.)) == null)) end;
def add($ref; $text; $ctx; $state; $title):
  . as $st
  | ({context: $ctx} | parts) as $p
  | cand($p.rest; (if $title != "" then $title else $text end)) as $c0
  | ($c0 | uniq($st.threads | map(.slug))) as $slug
  | $st
  | .threads += [{slug: $slug, title: ($title | if . == "" then $text else . end | .[0:120]),
                  state: $state, question: (if $state == "waiting-on-you" then $text else "" end),
                  question_ref: (if $state == "waiting-on-you" then $ref else "" end),
                  question_at: (if $state == "waiting-on-you" then $now else "" end),
                  links: {tasks: (if ($p.t // "") != "" then ["T" + $p.t] else [] end), prs: [],
                          jobs: (if ($p.r // "") != "" and (($st.threads | map(.links.jobs[]) | index($p.r | tonumber)) == null) then [($p.r | tonumber)] else [] end), decisions: []},
                  briefing: $ctx, created_at: $now, updated_at: $now}]
  | .aliases[$ref] = $slug
  | (if ($p.r // "") != "" and .aliases["r" + ($p.r | tonumber | tostring)] == null then .aliases["r" + ($p.r | tonumber | tostring)] = $slug else . end);
reduce .next[] as $n (.;
  if (.aliases[$n.ref] != null) then . else add($n.ref; $n.text; $n.context; "waiting-on-you"; "") end)
| reduce .parked[] as $k (.;
  if (.aliases[$k.id] != null) then . else add($k.id; ($k.title // $k.id); $k.context; "parked"; ($k.title // "")) end)
JQ
)

thread-migrate() {
  thread-args "$@" || return 2
  [[ ${#POS[@]} -eq 0 ]] || { echo "usage: ledger.sh thread migrate [--dry-run]" >&2; return 2; }
  local before; before=$(ledger-read)
  if [[ "$TH_DRY" == true ]]; then
    printf '%s' "$before" | jq -r --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" ".aliases as \$a0 | .threads as \$t0 | $THREAD_MIGRATE_JQ
      | (.threads | map(.slug)) as \$all | (\$t0 | map(.slug)) as \$had
      | (\$all - \$had) as \$new
      | (\"would add \" + (\$new | length | tostring) + \" thread(s)\"),
        (.threads[] | select(.slug as \$s | \$new | index(\$s)) | \"  \" + .slug + \" [\" + .state + \"] \" + .title)"
    return 0
  fi
  ledger-update "$THREAD_MIGRATE_JQ" || return 1
  jq -r --argjson b "$(printf '%s' "$before" | jq '.threads | length')" \
    '"threads: \($b) -> \(.threads | length)"' <<<"$LEDGER_LAST"
}

ledger-thread() {
  local sub="${1:-list}"; shift || true
  case "$sub" in
    add)
      thread-args "$@" || return 2
      local slug="${POS[0]:-}"
      thread-slug-ok "$slug" || return 2
      [[ "$TH_HAVE_TITLE" == true && -n "$TH_TITLE" ]] || { echo "ledger: thread add needs --title" >&2; return 2; }
      local st="${TH_STATE:-open}"
      [[ "$TH_HAVE_Q" == true && -n "$TH_Q" && "$TH_HAVE_STATE" == false ]] && st="waiting-on-you"
      ledger-update 'if (.threads | map(.slug) | index($s)) != null or .aliases[$s] != null then error("exists")
        else .threads += [{slug: $s, title: $t, state: $st, question: $q, question_ref: "", question_at: (if $q == "" then "" else $now end),
                           links: {tasks: (if $tk == "" then [] else [$tk] end), prs: [], jobs: [], decisions: []},
                           briefing: $c, created_at: $now, updated_at: $now}] end' \
        --arg s "$slug" --arg t "$TH_TITLE" --arg st "$st" --arg q "$TH_Q" --arg c "$TH_CTX" --arg tk "$TH_TASK" \
        || { echo "ledger: thread $slug already exists (or is an alias)" >&2; return 1; }
      printf '%s\n' "$slug"
      [[ "$TH_HAVE_CTX" == true && -n "$TH_CTX" ]] || echo "ledger: warning: thread $slug has no briefing (pass --context <abs path>)" >&2 ;;
    set)
      thread-args "$@" || return 2
      local th; th=$(thread-resolve "${POS[0]:-}") || { echo "ledger: unknown thread: ${POS[0]:-}" >&2; return 1; }
      [[ "$TH_HAVE_TITLE" == false || -n "$TH_TITLE" ]] || { echo "ledger: empty --title" >&2; return 2; }
      local x; x=$(jq -nc --arg t "$TH_TITLE" --arg q "$TH_Q" --arg s "$TH_STATE" --arg c "$TH_CTX" \
        --argjson ht "$TH_HAVE_TITLE" --argjson hq "$TH_HAVE_Q" --argjson hs "$TH_HAVE_STATE" --argjson hc "$TH_HAVE_CTX" \
        '(if $ht then {title: $t} else {} end) + (if $hq then {question: $q, question_ref: ""} else {} end)
         + (if $hs then {state: $s} else {} end) + (if $hc then {briefing: $c} else {} end)')
      ledger-update '.threads |= map(if .slug == $s then . + $x + {updated_at: $now}
          + (if ($x | has("question")) then {question_at: (if $x.question == "" then "" else $now end)} else {} end)
          | (if ($x | has("question")) and $x.question == "" and ($x | has("state") | not) and .state == "waiting-on-you" then .state = "open" else . end) else . end)' \
        --arg s "$th" --argjson x "$x" ;;
    ask)
      local th q; th=$(thread-resolve "${1:-}") || { echo "ledger: unknown thread: ${1:-}" >&2; return 1; }
      q=$(ledger-text "${2:-}"); [[ -n "$q" ]] || { echo "ledger: empty question" >&2; return 2; }
      ledger-update '.threads |= map(if .slug == $s then .question = $q | .question_ref = "" | .question_at = $now
          | .state = "waiting-on-you" | .updated_at = $now else . end)' --arg s "$th" --arg q "$q" ;;
    answer)
      local th; th=$(thread-resolve "${1:-}") || { echo "ledger: unknown thread: ${1:-}" >&2; return 1; }
      local qr; qr=$(ledger-read | jq -r --arg s "$th" '.threads[] | select(.slug == $s) | .question_ref')
      ledger-update '.threads |= map(if .slug == $s then .question = "" | .question_ref = "" | .question_at = ""
            | .state = (if .state == "waiting-on-you" then "open" else .state end) | .updated_at = $now else . end)' --arg s "$th" || return 1
      [[ -z "$qr" ]] || ledger-done "$qr" ;;
    state)
      local th; th=$(thread-resolve "${1:-}") || { echo "ledger: unknown thread: ${1:-}" >&2; return 1; }
      thread-state-ok "${2:-}" || return 2
      ledger-update '.threads |= map(if .slug == $s then .state = $st | .updated_at = $now else . end)' --arg s "$th" --arg st "$2" ;;
    link)
      local th kind="${2:-}" val="${3:-}" key; th=$(thread-resolve "${1:-}") || { echo "ledger: unknown thread: ${1:-}" >&2; return 1; }
      case "$kind" in
        task) [[ "$val" =~ ^[Tt]([0-9]{8}-[0-9]{6}|[0-9]{1,6})$ ]] || { echo "ledger: task must look like T20261121-412600: $val" >&2; return 2; }
          val="T${val:1}"; key=tasks ;;
        pr) [[ "$val" =~ ^[A-Za-z0-9._/#-]{1,80}$ ]] || { echo "ledger: bad pr reference: $val" >&2; return 2; }; key=prs ;;
        job) val="${val#[rR]}"; ledger-int "$val" || return 2; val=$((10#$val)); key=jobs ;;
        decision) val=$(decisions-id "$val") || return 2; key=decisions ;;
        *) echo "usage: ledger.sh thread link <handle> task|pr|job|decision <value>" >&2; return 2 ;;
      esac
      ledger-update '(if $k == "jobs" then .threads |= map(if .slug != $s then .links.jobs -= [$v] else . end) else . end)
        | .threads |= map(if .slug == $s then .links[$k] = ((.links[$k] + [$v]) | unique) | .updated_at = $now else . end)
        | (if $k == "jobs" then .aliases["r" + ($v | tostring)] = $s | .running |= map(if .job == $v then .thread = $s else . end) else . end)' \
        --arg s "$th" --arg k "$key" --argjson v "$([[ "$key" == jobs ]] && echo "$val" || jq -nc --arg v "$val" '$v')" ;;
    alias)
      local old th; old=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
      [[ "$old" =~ ^[a-z0-9][a-z0-9._-]{0,39}$ ]] || { echo "ledger: bad alias name: ${1:-}" >&2; return 2; }
      [[ "$old" =~ ^[nrkd][0-9]+$ ]] && old="${old:0:1}$((10#${old:1}))"
      th=$(thread-resolve "${2:-}") || { echo "ledger: unknown thread: ${2:-}" >&2; return 1; }
      ledger-update 'if (.threads | map(.slug) | index($a)) != null then error("is a slug") else .aliases[$a] = $s end' --arg a "$old" --arg s "$th" \
        || { echo "ledger: $old is already a thread slug" >&2; return 1; } ;;
    merge)
      local from into; from=$(thread-resolve "${1:-}") || { echo "ledger: unknown thread: ${1:-}" >&2; return 1; }
      into=$(thread-resolve "${2:-}") || { echo "ledger: unknown thread: ${2:-}" >&2; return 1; }
      [[ "$from" != "$into" ]] || { echo "ledger: cannot merge a thread into itself" >&2; return 2; }
      ledger-read | jq -e --arg f "$from" --arg i "$into" '(.threads[] | select(.slug == $f)) as $F | (.threads[] | select(.slug == $i)) as $I
        | $F.question != "" and $I.question != ""' >/dev/null 2>&1 \
        && echo "ledger: warning: both threads have an open question; $into keeps its own, the question of $from is dropped (answer or move it first)" >&2
      ledger-update '(first(.threads[] | select(.slug == $f)) // error("gone")) as $F
        | .threads |= map(if .slug == $i then
            .links.tasks = ((.links.tasks + $F.links.tasks) | unique) | .links.prs = ((.links.prs + $F.links.prs) | unique)
            | .links.jobs = ((.links.jobs + $F.links.jobs) | unique) | .links.decisions = ((.links.decisions + $F.links.decisions) | unique)
            | (if .question == "" and $F.question != "" then .question = $F.question | .question_ref = $F.question_ref | .question_at = $F.question_at
                 | .state = (if .state == "open" and $F.state == "waiting-on-you" then "waiting-on-you" else .state end) else . end)
            | (if .briefing == "" then .briefing = $F.briefing else . end) | .updated_at = $now else . end)
          | .threads |= map(select(.slug != $f))
          | .aliases |= with_entries(if .value == $f then .value = $i else . end)
          | .aliases[$f] = $i
          | .running |= map(if .thread == $f then .thread = $i else . end)' --arg f "$from" --arg i "$into" ;;
    resolve)
      local out rc=0; out=$(thread-resolve "${1:-}") || rc=$?
      [[ $rc -eq 0 ]] || { [[ $rc -eq 3 ]] && echo "ledger: ${1:-} links to several threads; name one" >&2 || echo "ledger: unknown thread: ${1:-}" >&2; return $rc; }
      printf '%s\n' "$out" ;;
    list)
      thread-args "$@" || return 2
      if [[ "$TH_JSON" == true ]]; then
        ledger-read | jq -c --arg st "$TH_STATE" '.threads | map(select($st == "" or .state == $st))'
      else
        ledger-read | jq -r --arg st "$TH_STATE" '.threads[] | select($st == "" or .state == $st) | [.slug, .state, .title, .question] | @tsv'
      fi ;;
    show)
      thread-args "$@" || return 2
      local th; th=$(thread-resolve "${POS[0]:-}") || { echo "ledger: unknown thread: ${POS[0]:-}" >&2; return 1; }
      if [[ "$TH_JSON" == true ]]; then
        ledger-read | jq -c --arg s "$th" '(.threads[] | select(.slug == $s)) + {aliases: [.aliases | to_entries[] | select(.value == $s) | .key]}'
      else
        ledger-read | jq -r --arg s "$th" '.aliases as $a | .threads[] | select(.slug == $s) |
          "\(.slug) [\(.state)] \(.title)"
          + (if .question != "" then "\n  question: \(.question)" else "" end)
          + (if .briefing != "" then "\n  briefing: \(.briefing)" else "" end)
          + (if (.links.tasks | length) > 0 then "\n  tasks: \(.links.tasks | join(" "))" else "" end)
          + (if (.links.prs | length) > 0 then "\n  prs: \(.links.prs | join(" "))" else "" end)
          + (if (.links.jobs | length) > 0 then "\n  jobs: \(.links.jobs | map("r\(.)") | join(" "))" else "" end)
          + (if (.links.decisions | length) > 0 then "\n  decisions: \(.links.decisions | join(" "))" else "" end)
          + ([$a | to_entries[] | select(.value == $s) | .key] as $al | if ($al | length) > 0 then "\n  old refs: \($al | join(" "))" else "" end)'
      fi ;;
    default)
      # The thread a reply without a prefix answers: the only thread waiting on the owner. Exit 3 (candidates on stderr) when none or several.
      local w; w=$(ledger-read | jq -r '.threads[] | select(.state == "waiting-on-you") | .slug')
      local cnt=0; [[ -z "$w" ]] || cnt=$(printf '%s\n' "$w" | wc -l)
      if [[ $cnt -eq 1 ]]; then printf '%s\n' "$w"; return 0; fi
      if [[ $cnt -eq 0 ]]; then echo "ledger: no thread is waiting on you; name one" >&2
      else echo "ledger: several threads wait on you, name one: $(printf '%s' "$w" | tr '\n' ' ')" >&2; fi
      return 3 ;;
    migrate) thread-migrate "$@" ;;
    *) echo "usage: ledger.sh thread add|set|ask|answer|state|link|alias|merge|resolve|default|list|show|migrate (see hud/scripts/ledger-threads.sh)" >&2; return 2 ;;
  esac
}
