#!/usr/bin/env bash
# Job ledger writer for the HUD "jobs" section (schema v4; v3 files load unchanged and are migrated, with a .bak copy, on the first write).
#
#   ledger.sh start <n> <title> [--context <abs-path>]   job r<n> started (lifetime_jobs = highest n ever)
#       start also takes [--started-at HH:MM] [--prompt-file <abs-path> | --prompt-stdin] [--agent <type[/model]>] [--flags a,b]
#       (flags: autopilot, needs-confirmation, detached, repo-changing); --prompt-stdin saves stdin as <ledger dir>/ccxp-prompts/<n>.md (mode 600)
#       start also takes [--task T<id> | --no-task "<reason>"]: a repo-changing row needs one of them (check fails with NO-TASK, reply shows
#       "(no task)", finish warns on stderr); a repeated start keeps what is stored
#   ledger.sh finish <n>                                 job r<n> no longer running (drops its saved prompt copy)
#   ledger.sh stats [--json]      jobs started in the rolling last 24 h vs the lifetime average per day (read-only; see ledger-stats)
#   ledger.sh reconcile --alive <n,n,...|->              print running rows NOT in the alive list, one TSV line each:
#                                 job title context prompt started_at agent flags resumed prompt_check started_on   ("-" = empty / no prompt file)
#   ledger.sh set-started <n> HH:MM   set a running row's start time (24h, validated)
#   ledger.sh resumed <n>         count a restart of running row r<n> (keeps its number)
#   ledger.sh park <k> [--context <abs-path>] [--title <t>]   park id k<k> (k5, K5 or 5 all mean k5); re-park updates
#   ledger.sh unpark <k>
#   ledger.sh set-parked <n>      DEPRECATED no-op (the parked count is the array length)
#   ledger.sh next add "<text>" [--context <abs-path>] [--ref n<k>]   open a "Next:" item; prints its ref
#                                 (auto-increments the n counter; --ref picks one, error if taken)
#                                 warns on stderr (exit status unchanged) when the context file name does not start with "<ref>-";
#                                 convention n<k>-r<job>-t<taskid>-<slug>.md (parts n, r, t in that order, each left out when absent; legacy
#                                 n<k>-j<job>-<slug>[-t<taskid>].md, n<k>-<slug>[-T<taskid>].md, j/r/k<n>- names stay accepted):
#                                 reserve with "ref next n", write the file, then add --ref n<k>
#   ledger.sh ctxname <file>      parse a context file name into "n= r= t= slug=" (legacy j<job> prints as r, trailing -t<taskid> as t)
#   ledger.sh next done <ref>     close it (n3, N3 or 3; legacy i3/a2 refs work too); kept in "done" (last 20)
#   ledger.sh next set <ref> [--text <t>] [--context <abs-path>]   edit an open item
#   ledger.sh set-counter <n|s|k> <value>   set a ref counter exactly (to initialise it)
#   ledger.sh lint-profile        warn (exit 0) about active decisions whose --scope repo:<name> belongs to the other Claude profile; names `move` as the repair
#   ledger.sh move <n<k>|d<n>|thread> --to-ledger <path>   copy a Next item, decision or thread into another profile's ledger (new ref
#                                 there, own counters), then close the source with a pointer; target first, a failure leaves the source open
#   ledger.sh context set <d<n>|n<k>|i<k>|a<k>|r<n>|k<n>> <abs path>   repoint the stored context of a decision (live file only),
#                                 a Next or Done row (every match), a running job or a parked item; prints "<id>: <path>".
#                                 The path must exist (regular file, no symlink, no . .. // parts, at most 500 chars) inside the context dir
#                                 (${CCXP_CONTEXT_DIR:-<profile dir>/ccxp-context}). Exit 2 bad id or path, 1 refused (unknown id, bad file).
#                                 Locking: decisions use their lock; ledger rows a <ledger>.lock that only `context set` takes, so run a batch
#                                 while no other ledger call runs. No .bak copy (the atomic temp file + mv is the safety net).
#   ledger.sh render              print Next / Running / Parked as the reply sections + a "Ledger:" line
#   ledger.sh reply [--tldr "<text>"]   the reply tail, plain text, to paste verbatim: Running (r<n> [HH:MM] title, context file:// url),
#                                 Next: (n<k>, context file:// url), Parked: (k<n>, context file:// url), then "Ledger: <abs path of ccxp-ledger.md>"
#                                 With threads (ledger.sh thread ...) reply/render group by thread instead: "Waiting on you:", "Open:", "Parked:" thread
#                                 blocks (question, tasks, PRs, briefing, the thread's running r<n> rows), then "Unthreaded:"; see agent-pairing/threads.md
#   ledger.sh check <replyfile|->   compare the r<n>/n<k>/k<n> refs that open a line of a draft reply with the ledger;
#                                 prints each MISSING (in ledger, not in reply) / EXTRA (in reply, not in ledger) ref, and each
#                                 NO-CONTEXT ref (a running, next or parked item with an empty context); with threads also MISSING/EXTRA
#                                 "thread <slug>" lines and NO-BRIEFING thread <slug>; exit 1 on any
#   context is required for every running, next and parked item: reply shows "context: MISSING", next add / park warn on stderr
#   ledger.sh input|action add|done   DEPRECATED aliases of next add|done
#   ledger.sh ref next <n|s|k>    allocate and print the next ref (for s and k)
#   ledger.sh ref bump <ref>      raise that prefix's counter to at least this number (n22)
#   ledger.sh thread add|set|ask|answer|state|link|alias|merge|resolve|default|list|show|migrate   thread handles (slug + task); see ledger-threads.sh
#       start and next add also take [--thread <slug|n<k>|r<n>|k<n>>]; CCXP_THREAD in the environment is the default for start
#   ledger.sh show [--brief]      print the ledger JSON, or one summary line (never fails)
#   ledger.sh authz list [--json]            one TSV line per key: key value note quote date (unlisted keys read as no)
#   ledger.sh authz show [<key>]             <key>: yes|no (default no); no key: the effective list as JSON
#   ledger.sh authz set <key> yes|no [--quote "<owner words>"] [--note "<text>"]   owner's typed words only; yes requires --quote
#     (ccxp-authz.json next to the ledger, mode 600, atomic; once it exists reply/render add an "Authorization:" section)
#
# File: ${CCXP_LEDGER_FILE:-<profile>/ccxp-ledger.json}
# {"schema":4,"updated_at","next_job","lifetime_jobs",
#  "running":[{"job","title","context","prompt","agent","flags","task","no_task","thread","resumed","started_at"}],  (started_at = HH:MM local;
#                prompt = abs path of the saved job prompt, "" = not resumable; resumed = restart count)
#  "next":[{"ref","text","context","added_at"}],
#  "done":[{"ref","text","context","closed_at"}],           (closed Next items, newest last, max 20)
#  "parked":[{"id","context","title"?}],
#  "threads":[{"slug","title","state":open|waiting-on-you|parked|closed,"question","question_ref","question_at",
#              "links":{"tasks","prs","jobs","decisions"},"briefing","created_at","updated_at"}],
#  "aliases":{"n12":"slug","r45":"slug","k3":"slug"},   (old refs resolve here, counters keep running so a ref is never issued twice)
#  "ref_counters":{"n","s","k"}}
# The JSON is the source of truth: compose replies from `render`/`show`, change it only via this script.
# context = absolute path of a context file ("" when none); this script only stores it.
# After every write, ccxp-ledger.md (same dir, same base name) is re-rendered: running, Next and
# parked items, each with ONE plain file:// URL (url-encoded absolute context path; cmd-clickable in vscode/terminal).
# Migration (first write onto an older file): the old file is copied to
# <file>.bak-<UTC timestamp>-<pid>, parked_ids become parked items with empty context, inputs/actions
# merge into next (legacy refs kept), the parked count and i/a counters are dropped. A legacy
# parked count larger than the ids it came with is reported on stderr (no placeholders invented).
# Text is cut to 300 chars, control chars stripped.
# Writes are atomic (temp file + mv); a missing or corrupt file starts fresh.
# Start log: `start` of a NEW job also appends "<epoch>\t<n>" to <ledger dir>/ccxp-ledger-starts.log (same base
# name, `-starts.log`; mode 600, append-only, no titles). The first time the log is created while the ledger
# already counts jobs, a one-time seed line `#seed\t<first-job estimate epoch>\t<log began epoch>` goes first, so the
# lifetime average is meaningful from day one (the estimate is the oldest `<ledger>.bak-<UTC stamp>` migration
# backup, else the moment the log began). `stats` reads it; nothing else writes it.
# Not locked: concurrent writers are last-write-wins (except decisions, and `context set`, which only excludes other `context set` calls).
# Titles and paths only, NEVER secrets.


# Active profile dir (CCXP_PROFILE_DIR), see _session/profile-dir.sh.
# shellcheck source=/dev/null
[ -r "$(dirname "${BASH_SOURCE[0]}")/../../_session/profile-dir.sh" ] && . "$(dirname "${BASH_SOURCE[0]}")/../../_session/profile-dir.sh"
# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]}")/../../_session/lock.sh"
# shellcheck source=/dev/null
. "$(dirname "${BASH_SOURCE[0]}")/ledger-threads.sh"
ledger-file() {
  printf '%s' "${CCXP_LEDGER_FILE:-${CCXP_PROFILE_DIR:-}/ccxp-ledger.json}"
}

ledger-md-file() {
  local f; f=$(ledger-file)
  printf '%s.md' "${f%.json}"
}

ledger-starts-file() {
  local f; f=$(ledger-file)
  printf '%s-starts.log' "${f%.json}"
}

# $1 fallback epoch -> best estimate of when the first job started: the oldest `<ledger>.bak-<UTC stamp>-<pid>`
# migration backup next to the ledger, else the fallback.
ledger-first-estimate() {
  local f b st first=""
  f=$(ledger-file)
  while IFS= read -r b; do
    st="${b##*.bak-}"; st="${st%%-*}"
    [[ "$st" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || continue
    st=$(printf '%s' "$st" | jq -R 'try (strptime("%Y%m%dT%H%M%SZ") | mktime) catch empty' 2>/dev/null) || continue
    [[ "$st" =~ ^[0-9]+$ ]] || continue
    [[ -z "$first" || "$st" -lt "$first" ]] && first="$st"
  done < <(compgen -G "$f.bak-*" 2>/dev/null)
  printf '%s' "${first:-$1}"
}

# $1 job number -> append its start to the start log unless the job is already running or already logged.
# Best-effort: a failure here never fails `start`.
ledger-log-start() {
  local n="$1" lf cur now first
  lf=$(ledger-starts-file); now="${LEDGER_NOW:-$(date +%s)}"
  cur=$(ledger-read)
  printf '%s' "$cur" | jq -e --argjson n "$n" '[.running[] | select(.job == $n)] | length == 0' >/dev/null 2>&1 || return 0
  [[ -f "$lf" ]] && grep -q -E "^[0-9]+"$'\t'"$n\$" "$lf" 2>/dev/null && return 0
  mkdir -p "$(dirname "$lf")" 2>/dev/null || return 0
  if [[ ! -f "$lf" ]]; then
    : > "$lf" 2>/dev/null && chmod 600 "$lf" 2>/dev/null || return 0
    if printf '%s' "$cur" | jq -e '.lifetime_jobs > 0' >/dev/null 2>&1; then
      first=$(ledger-first-estimate "$now")
      printf '#seed\t%s\t%s\n' "$first" "$now" >> "$lf" 2>/dev/null || true
    fi
  fi
  printf '%s\t%s\n' "$now" "$n" >> "$lf" 2>/dev/null || true
  return 0
}

# stats [--json]: jobs STARTED in the rolling last 24 h (now-86400 < ts <= now) against the lifetime average per day.
#   - the unit is the job START (the log has no finish times);
#   - lifetime jobs = the ledger's lifetime_jobs (highest number ever), or the logged starts when larger;
#   - lifetime days = max(1, (now - first job) / 86400); first job = the seed estimate, else the oldest logged start;
#   - trend compares jobs_24h with the average rounded to 1 decimal: up|down|flat (as autopilot stats);
#   - `approx` (the 24h count may be too low) when the log does not reach back over the whole window: no log yet,
#     or it began less than 24 h ago on top of a seed; `avg_approx` when the first-job time is an estimate (a seed
#     or no log). Nothing is printed for a ledger that has never counted a job. Never fails.
ledger-stats() {
  local json=0 lf now life out
  case "${1:-}" in --json) json=1 ;; '') ;; *) echo "usage: ledger.sh stats [--json]" >&2; return 2 ;; esac
  lf=$(ledger-starts-file); now="${LEDGER_NOW:-$(date +%s)}"
  life=$(ledger-read | jq '.lifetime_jobs' 2>/dev/null) || life=0
  [[ -f "$lf" ]] || lf=/dev/null
  out=$(jq -n -R -c --argjson now "$now" --argjson life "${life:-0}" --argjson est "$(ledger-first-estimate "$now")" '
    def r2: (. * 100 | round) / 100;
    [inputs | split("\t")] as $rows
    | ([$rows[] | select(.[0] == "#seed" and (.[1] | test("^[0-9]+$")) and (.[2] | test("^[0-9]+$"))) | {first: (.[1] | tonumber), began: (.[2] | tonumber)}] | .[0]) as $seed
    | [$rows[] | select((.[0] | test("^[0-9]+$")) and (.[0] | tonumber) <= $now) | (.[0] | tonumber)] as $t
    | ($now - 86400) as $cut
    | ([$life, ($t | length)] | max) as $lt
    | ([($seed.first // null), ($t | min)] | map(select(. != null)) | min // $est) as $first
    | ((($now - $first) / 86400) | if . < 1 then 1 else . end) as $days
    | ($lt / $days | r2) as $avg
    | ($t | map(select(. > $cut)) | length) as $n24
    | ((($t | length) == 0) or ($seed != null and $seed.began > $cut)) as $approx
    | select($lt > 0)
    | {approx: $approx, avg_approx: ($seed != null or ($t | length) == 0), jobs_24h: $n24, lifetime_jobs: $lt, lifetime_days: ($days | r2), avg_jobs_day: $avg,
       trend: (($avg * 10 | round) / 10 | if $n24 > . then "up" elif $n24 < . then "down" else "flat" end)}' "$lf" 2>/dev/null) || out=""
  [[ -n "$out" ]] || return 0
  if [[ $json == 1 ]]; then printf '%s\n' "$out"; return 0; fi
  printf '%s' "$out" | jq -r '"24h: \(if .approx then "~" else "" end)\(.jobs_24h) jobs started · lifetime \(.lifetime_jobs) jobs over \(.lifetime_days) days · average \(if .avg_approx then "~" else "" end)\(.avg_jobs_day)/day"'
}

LEDGER_EMPTY='{"schema":4,"lifetime_jobs":0,"running":[],"next":[],"parked":[],"threads":[],"aliases":{},"ref_counters":{"n":0,"s":0,"k":0}}'

# jq defs for the task-per-job rule: a repo-changing row (flag) with neither a task id nor a declared --no-task reason is "untasked";
# tasknote is the text shown after its title in Running rows (empty for other rows).
LEDGER_JQ_TASK='def rc: ((.flags | split(",") | index("repo-changing")) != null);
  def untasked: rc and .task == "" and .no_task == "";
  def tasknote: if rc and .task == "" then (if .no_task != "" then " (no task: " + .no_task + ")" else " (no task)" end) else "" end;
'

# Stored form of a path under the profile dir: "${CLAUDE_CONFIG_DIR}/<rest>" (literal text, d82), so a renamed profile dir
# keeps working; paths outside it stay absolute. Reads expand it against the current profile dir (CCXP_PROFILE_DIR),
# writes collapse it. Old absolute rows read unchanged. Pass --arg P "${CCXP_PROFILE_DIR:-}".
LEDGER_JQ_PATHS='def pb: ($P | rtrimstr("/"));
  def xp: if pb != "" and type == "string" and startswith("${CLAUDE_CONFIG_DIR}/") then pb + "/" + ltrimstr("${CLAUDE_CONFIG_DIR}/") else . end;
  def cp: if pb != "" and type == "string" and startswith(pb + "/") then "${CLAUDE_CONFIG_DIR}/" + ltrimstr(pb + "/") else . end;
  def mp(f): (if has("running") then .running |= map(.context |= f | .prompt |= f) else . end)
    | (if has("next") then .next |= map(.context |= f) else . end)
    | (if has("done") then .done |= map(.context |= f) else . end)
    | (if has("parked") then .parked |= map(.context |= f) else . end)
    | (if has("threads") then .threads |= map(.briefing |= f) else . end)
    | (if has("decisions") then .decisions |= map(.context |= f) else . end);
'

# Current ledger, normalized to v3; defaults when missing/corrupt. Reads old shapes too.
ledger-read() {
  local f out; f=$(ledger-file)
  out=$(jq -c --arg P "${CCXP_PROFILE_DIR:-}" "$LEDGER_JQ_PATHS"'if type == "object" then . else {} end
    | {schema: 4,
       updated_at: (.updated_at | strings // ""),
       lifetime_jobs: (.lifetime_jobs | numbers // 0),
       running: [(.running // [])[] | select(type == "object")
                 | {job: (.job | numbers // 0), title: (.title | strings // ""), context: (.context | strings // ""),
                  prompt: (.prompt | strings // ""), sha: (.sha | strings // ""), started_on: (.started_on | strings // ""), agent: (.agent | strings // ""), flags: (.flags | strings // ""),
                  task: (.task | strings // ""), no_task: (.no_task | strings // ""), thread: (.thread | strings // ""),
                  resumed: (.resumed | numbers // 0), started_at: (.started_at | strings // "")}],
       next: [((.next // []) + (.inputs // []) + (.actions // []))[]
              | select(type == "object" and (.ref | strings))
              | {ref, text: (.text | strings // ""), context: (.context | strings // ""), added_at: (.added_at | strings // "")}],
       done: [(.done // [])[] | select(type == "object" and (.ref | strings))
              | {ref, text: (.text | strings // ""), context: (.context | strings // ""), closed_at: (.closed_at | strings // "")}],
       parked: [(if (.parked | type) == "array" then .parked else [(.parked_ids // [])[]] end)[]
                | (if type == "string" then {id: .} elif type == "object" then . else {} end)
                | select(.id | strings)
                | {id, context: (.context | strings // "")} + (if (.title | strings // "") != "" then {title} else {} end)],
       threads: [(.threads // [])[] | select(type == "object" and (.slug | strings))
                 | (.links | if type == "object" then . else {} end) as $l
                 | {slug, title: (.title | strings // ""),
                    state: (if (.state | strings // "open") | IN("open", "waiting-on-you", "parked", "closed") then .state // "open" else "open" end),
                    question: (.question | strings // ""), question_ref: (.question_ref | strings // ""), question_at: (.question_at | strings // ""),
                    links: {tasks: [($l.tasks // [])[] | strings], prs: [($l.prs // [])[] | strings],
                            jobs: [($l.jobs // [])[] | numbers], decisions: [($l.decisions // [])[] | strings]},
                    briefing: (.briefing | strings // ""), created_at: (.created_at | strings // ""), updated_at: (.updated_at | strings // "")}],
       aliases: (.aliases | if type == "object" then with_entries(select(.value | type == "string")) else {} end),
       ref_counters: ((.ref_counters | if type == "object" then . else {} end) as $c
                      | {n: ($c.n | numbers // 0), s: ($c.s | numbers // 0), k: ($c.k | numbers // 0)})}
    | mp(xp)' \
    "$f" 2>/dev/null) || out=""
  printf '%s' "${out:-$LEDGER_EMPTY}"
}

# Render the markdown view of a normalized ledger ($1 = JSON) into ccxp-ledger.md. Best-effort.
ledger-render() {
  local md tmp; md=$(ledger-md-file)
  tmp=$(mktemp "$md.XXXXXX") || return 0
  if printf '%s' "$1" | jq -r --arg md "$md" --argjson az "$(authz-effective-if-file)" "$LEDGER_JQ_TASK"'
      def enc: split("/") | map(@uri) | join("/");
      def item($head): "- " + $head + "\n  "
        + (if .context != "" then "file://" + (.context | enc) else "(none)" end);
      def sect($name; $items): "## " + $name + " (" + ($items | length | tostring) + ")\n"
        + (if ($items | length) == 0 then "- none" else ($items | join("\n")) end) + "\n";
      "# CCXP ledger\n\nUpdated: " + (.updated_at // "") + "\n\nLedger: file://" + ($md | enc) + "\n\n"
      + (if (.threads | length) == 0 then "" else sect("Threads"; [.threads[] | select(.state != "closed")
          | "- \(.slug) [\(.state)] \(.title)" + (if .question != "" then " | " + .question else "" end) + "\n  "
            + (if .briefing != "" then "file://" + (.briefing | enc) else "(none)" end)]) + "\n" end)
      + sect("Running"; [.running[] | item("r\(.job) [\(if .started_at != "" then .started_at else "--:--" end)] \(.title)\(tasknote)")]) + "\n"
      + sect("Next"; [.next[] | item("\(.ref) \(.text)")]) + "\n"
      + sect("Parked"; [.parked[] | item(.id + (if .title then " " + .title else "" end))])
      + (if ($az | length) == 0 then "" else "\n" + sect("Authorization"; [$az[] | "- " + .key + ": " + .value]) end)' > "$tmp" 2>/dev/null; then
    chmod 600 "$tmp" 2>/dev/null
    mv "$tmp" "$md" 2>/dev/null || unlink "$tmp" 2>/dev/null
  else
    unlink "$tmp" 2>/dev/null
  fi
  return 0
}

# Copy an existing pre-v3 (or unreadable) file aside before its first v3 write; report a legacy
# parked count that exceeds its ids.
ledger-migrate-backup() {
  local f="$1"
  [[ -s "$f" ]] || return 0
  jq -e '.schema == 4' "$f" >/dev/null 2>&1 && return 0
  cp -p "$f" "$f.bak-$(date -u +%Y%m%dT%H%M%SZ)-$$" 2>/dev/null \
    || { echo "ledger: cannot back up $f; not migrating" >&2; return 1; }
  jq -r 'select(type == "object" and (.parked | type) == "number")
    | select(.parked > ((.parked_ids // []) | length))
    | "ledger: migrated old file: legacy parked count \(.parked) > \((.parked_ids // []) | length) ids; kept the ids only"' \
    "$f" >&2 2>/dev/null || true
}

# $1 jq filter over the normalized ledger; remaining args are jq args.
ledger-update() {
  local filter="$1"; shift
  local f tmp cur
  f=$(ledger-file)
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 1
  if jq -e '(.schema | numbers // 0) > 4' "$f" >/dev/null 2>&1; then
    echo "ledger: $f has a newer schema than this script (4); not writing" >&2; return 1
  fi
  cur=$(ledger-read)
  tmp=$(mktemp "$f.XXXXXX") || return 1
  if printf '%s' "$cur" | jq -c "$@" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg P "${CCXP_PROFILE_DIR:-}" \
      "$LEDGER_JQ_PATHS$filter | .schema = 4 | .updated_at = \$now | .next_job = (.lifetime_jobs + 1) | mp(cp)" > "$tmp" 2>/dev/null && [[ -s "$tmp" ]]; then
    chmod 600 "$tmp" 2>/dev/null
    LEDGER_LAST=$(jq -c --arg P "${CCXP_PROFILE_DIR:-}" "${LEDGER_JQ_PATHS}mp(xp)" "$tmp")
    ledger-migrate-backup "$f" || { unlink "$tmp" 2>/dev/null; return 1; }
    mv "$tmp" "$f"
    ledger-render "$LEDGER_LAST"
  else
    unlink "$tmp" 2>/dev/null
    return 1
  fi
}

ledger-int() {
  [[ "$1" =~ ^[0-9]{1,9}$ ]] || { echo "ledger: not a number (1-9 digits): $1" >&2; return 2; }
}

ledger-kid() { local k; k=$(ledger-refnum "${1:-}") || return 2; printf 'k%s' "$k"; }

# $1 text, $2 max chars
ledger-clip() { printf '%s' "${1:-}" | tr -d '\000-\037\177' | jq -Rrs --argjson n "${2:-300}" '.[0:$n]'; }

ledger-text() { ledger-clip "${1:-}" 300; }

# --context value: empty or an absolute path
ledger-ctx() {
  local c; c=$(ledger-clip "${1:-}" 500)
  [[ -z "$c" || "$c" == /* ]] || { echo "ledger: --context must be an absolute path: $c" >&2; return 2; }
  printf '%s' "$c"
}

# Split args into POS (positional), CTX/HAVE_CTX (--context) and TTL/HAVE_TTL (--title).
ledger-args() {
  POS=(); CTX=""; TTL=""; TXT=""; REF=""; HAVE_CTX=false; HAVE_TTL=false; HAVE_TXT=false
  THR=""; HAVE_THR=false; QUOTE=""; NOTE=""; SCOPE=""; SRC=""; ENF=""; HAVE_SCOPE=false; ALL=false; JSON=false
  PF=""; AGT=""; FLG=""; TASK=""; NOTASK=""; HAVE_TASK=false; HAVE_NOTASK=false; HAVE_PF=false; HAVE_AGT=false; HAVE_FLG=false; PSTDIN=false; SAT=""; HAVE_SAT=false
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --context) [[ $# -ge 2 ]] || { echo "ledger: --context needs a path" >&2; return 2; }
        CTX=$(ledger-ctx "$2") || return 2; HAVE_CTX=true; shift 2 ;;
      --text) [[ $# -ge 2 ]] || { echo "ledger: --text needs a value" >&2; return 2; }
        TXT=$(ledger-clip "$2" 300); HAVE_TXT=true; shift 2 ;;
      --ref) [[ $# -ge 2 ]] || { echo "ledger: --ref needs a value" >&2; return 2; }
        [[ "$2" =~ ^[nN][0-9]{1,9}$ ]] || { echo "ledger: --ref must look like n12: $2" >&2; return 2; }
        REF="n$((10#${2:1}))"; shift 2 ;;
      --prompt-file) [[ $# -ge 2 ]] || { echo "ledger: --prompt-file needs a path" >&2; return 2; }
        PF=$(ledger-ctx "$2") || return 2; HAVE_PF=true; shift 2 ;;
      --prompt-stdin) PSTDIN=true; shift ;;
      --started-at) [[ $# -ge 2 ]] || { echo "ledger: --started-at needs HH:MM" >&2; return 2; }
        ledger-hm "$2" || return 2; SAT="$2"; HAVE_SAT=true; shift 2 ;;
      --agent) [[ $# -ge 2 ]] || { echo "ledger: --agent needs a value" >&2; return 2; }
        AGT=$(ledger-clip "$2" 80); HAVE_AGT=true; shift 2 ;;
      --flags) [[ $# -ge 2 ]] || { echo "ledger: --flags needs a value" >&2; return 2; }
        [[ -z "$2" || "$2" =~ ^(autopilot|needs-confirmation|detached|repo-changing)(,(autopilot|needs-confirmation|detached|repo-changing))*$ ]] \
          || { echo "ledger: --flags takes autopilot, needs-confirmation, detached, repo-changing (comma list): $2" >&2; return 2; }
        FLG="$2"; HAVE_FLG=true; shift 2 ;;
      --task) [[ $# -ge 2 ]] || { echo "ledger: --task needs a task id" >&2; return 2; }
        [[ "$2" =~ ^[Tt]([0-9]{8}-[0-9]{6}|[0-9]{1,6})$ ]] || { echo "ledger: --task must look like T20261121-412600: $2" >&2; return 2; }
        TASK="T${2:1}"; HAVE_TASK=true; shift 2 ;;
      --no-task) [[ $# -ge 2 && -n "$2" ]] || { echo "ledger: --no-task needs a reason" >&2; return 2; }
        NOTASK=$(ledger-bounded "$2" 200 --no-task) || return 2; HAVE_NOTASK=true; shift 2 ;;
      --thread) [[ $# -ge 2 ]] || { echo "ledger: --thread needs a slug or old ref" >&2; return 2; }
        THR="$2"; HAVE_THR=true; shift 2 ;;
      --quote) [[ $# -ge 2 ]] || { echo "ledger: --quote needs a value" >&2; return 2; }
        QUOTE=$(ledger-bounded "$2" 600 --quote) || return 2; shift 2 ;;
      --note) [[ $# -ge 2 ]] || { echo "ledger: --note needs a value" >&2; return 2; }
        NOTE=$(ledger-bounded "$2" 200 --note) || return 2; shift 2 ;;
      --scope) [[ $# -ge 2 ]] || { echo "ledger: --scope needs a value" >&2; return 2; }
        [[ "$2" =~ ^(global|repo:[A-Za-z0-9._-]{1,80})$ ]] || { echo "ledger: --scope must be global or repo:<name>: $2" >&2; return 2; }
        SCOPE="$2"; HAVE_SCOPE=true; shift 2 ;;
      --source) [[ $# -ge 2 ]] || { echo "ledger: --source needs a value" >&2; return 2; }
        SRC=$(ledger-bounded "$2" 120 --source) || return 2; shift 2 ;;
      --enforced-by) [[ $# -ge 2 ]] || { echo "ledger: --enforced-by needs a path or task id" >&2; return 2; }
        ENF=$(ledger-bounded "$2" 200 --enforced-by) || return 2; shift 2 ;;
      --all) ALL=true; shift ;;
      --json) JSON=true; shift ;;
      --title) [[ $# -ge 2 ]] || { echo "ledger: --title needs a value" >&2; return 2; }
        TTL=$(ledger-clip "$2" 120); HAVE_TTL=true; shift 2 ;;
      *) POS+=("$1"); shift ;;
    esac
  done
}

ledger-prefix() { [[ "${1:-}" =~ ^[nsk]$ ]] || { echo "ledger: prefix must be n, s or k: ${1:-}" >&2; return 2; }; }

# n3 / N3 / 3 -> 3 (legacy i3 / a3 also accepted)
ledger-refnum() {
  local n="${1:-}"; n="${n#[naskiNASKI]}"
  ledger-int "$n" || return 2
  [[ ${#n} -le 9 ]] || { echo "ledger: number too large: $n" >&2; return 2; }
  printf '%s' "$((10#$n))"
}

# $1 text, $2 context, $3 explicit ref (optional); prints the new n<k> ref
ledger-add() {
  local text; text=$(ledger-text "${1:-}")
  [[ -n "$text" ]] || { echo "ledger: empty text" >&2; return 2; }
  ledger-update '(if $r == "" then .ref_counters.n += 1
                  elif (.next | map(.ref) | index($r)) then error("ref taken")
                  else .ref_counters.n = ([.ref_counters.n, ($r[1:] | tonumber)] | max) end)
    | .next += [{ref: (if $r == "" then "n" + (.ref_counters.n | tostring) else $r end),
                 text: $t, context: $c, added_at: $now}]' \
    --arg t "$text" --arg c "${2:-}" --arg r "${3:-}" || { echo "ledger: could not add (ref already open?)" >&2; return 1; }
  jq -r '.next[-1].ref' <<<"$LEDGER_LAST"
}

# $1 ref: n3, N3, 3 (bare = n3), or a legacy i3 / a3
ledger-done() {
  local r="${1:-}" p="n" n
  [[ "$r" =~ ^[sSkK] ]] && { echo "ledger: next refs are n<k> (or legacy i/a): $r" >&2; return 2; }
  n=$(ledger-refnum "$r") || return 2
  [[ "$r" =~ ^[iaIA] ]] && p=$(printf '%s' "${r:0:1}" | tr 'IA' 'ia')
  ledger-update '(.next | map(select(.ref == $r))) as $hit
    | .next |= map(select(.ref != $r))
    | .done = ((.done + ($hit | map({ref, text, context, closed_at: $now}))) | .[-20:])
    | .threads |= map(if .question_ref == $r then .question = "" | .question_ref = "" | .question_at = ""
                        | .state = (if .state == "waiting-on-you" then "open" else .state end) else . end)' --arg r "$p$n"
}

# $1 ref; uses TXT/CTX/HAVE_* from ledger-args
ledger-set() {
  local n x; n=$(ledger-refnum "${1:-}") || return 2
  [[ "$HAVE_TXT" == false || -n "$TXT" ]] || { echo "ledger: empty --text" >&2; return 2; }
  x=$(jq -nc --arg c "$CTX" --arg t "$TXT" --argjson hc "$HAVE_CTX" --argjson ht "$HAVE_TXT" \
    '(if $hc then {context: $c} else {} end) + (if $ht then {text: $t} else {} end)')
  ledger-update 'if (.next | map(.ref) | index($r)) then .next |= map(if .ref == $r then . + $x else . end)
                 else error("unknown ref") end' --arg r "n$n" --argjson x "$x" \
    || { echo "ledger: no open item n$n" >&2; return 1; }
}

# Reply sections as plain text, ready to paste: Next, Running, Parked (empty ones omitted), then the Ledger line.
ledger-render-text() {
  local md dec; md=$(ledger-md-file)
  [[ "$md" == /* ]] || md="$(pwd)/$md"
  dec=$(decisions-summary)
  decisions-render-file
  if [[ $(ledger-read | jq '.threads | length') -gt 0 ]]; then ledger-reply "" yes; return; fi
  ledger-read | jq -r --arg md "$md" --arg dec "$dec" --argjson az "$(authz-effective-if-file)" "$LEDGER_JQ_TASK"'
    def enc: split("/") | map(@uri) | join("/");
    def ctx: if .context != "" then "\n  file://" + (.context | enc) else "" end;
    def sect($name; $rows): if ($rows | length) == 0 then empty else $name + "\n" + ($rows | join("\n")) + "\n" end;
    sect("Next:"; [.next[] | "**\(.ref)** \(.text)" + ctx]),
    sect("Running:"; [.running[] | "r\(.job) [\(if .started_at != "" then .started_at else "--:--" end)] \(.title)\(tasknote)" + ctx]),
    sect("Parked:"; [.parked[] | "**\(.id)**" + (if .title then " " + .title else "" end) + ctx]),
    (if ($az | length) == 0 then empty else sect("Authorization:"; [$az[] | "  " + .key + ": " + .value]) end),
    (if $dec != "" then $dec + "\n" else empty end),
    "Ledger: " + $md'
}

# Parse a context file name: tokens n|k<digits>-, then r|j<digits>- (j is legacy, printed as r), then t<8 digits>-<6 digits>-, each once
# and in that order; the first non-token starts the slug. A legacy trailing -t|T<taskid> is read as t. Prints "n= r= t= slug=".
ledger-ctxname() {
  local b="${1##*/}" n="" r="" t="" re_t='^[tT]([0-9]{8}-[0-9]{6})-(.*)$' re_tail='^(.*)-[tT]([0-9]{8}-[0-9]{6})$'
  b="${b%.md}"
  [[ "$b" =~ ^([nk][0-9]+)-(.*)$ ]] && { n="${BASH_REMATCH[1]}"; b="${BASH_REMATCH[2]}"; }
  [[ "$b" =~ ^[rj]([0-9]+)-(.*)$ ]] && { r="r${BASH_REMATCH[1]}"; b="${BASH_REMATCH[2]}"; }
  [[ "$b" =~ $re_t ]] && { t="t${BASH_REMATCH[1]}"; b="${BASH_REMATCH[2]}"; }
  [[ -z "$t" && "$b" =~ $re_tail ]] && { t="t${BASH_REMATCH[2]}"; b="${BASH_REMATCH[1]}"; }
  printf 'n=%s r=%s t=%s slug=%s\n' "$n" "$r" "$t" "$b"
}

# Reply tail in the user-mandated order (Running, Next, Parked, Ledger line), plain text, no markdown.
# $1 optional TL;DR text (printed first), $2 "no" to leave out the Decisions lines.
ledger-reply() {
  local md dec=""; md=$(ledger-md-file)
  [[ "$md" == /* ]] || md="$(pwd)/$md"
  [[ "${2:-}" == "no" ]] || dec=$(decisions-summary)
  ledger-read | jq -r --arg md "$md" --arg tldr "${1:-}" --arg dec "$dec" --argjson az "$(authz-effective-if-file)" "$LEDGER_JQ_TASK$LEDGER_JQ_THREADS"'
    def ctx: if .context != "" then "\n  file://" + (.context | enc) else "\n  context: MISSING" end;
    def sect($name; $rows): if ($rows | length) == 0 then empty else $name + "\n" + ($rows | join("\n")) + "\n" end;
    . as $L |
    (if $tldr != "" then "TL;DR: " + $tldr + "\n" else empty end),
    (if (.threads | length) > 0 then
      tgroup($L; "Waiting on you:"; "waiting-on-you"), tgroup($L; "Open:"; "open"), tgroup($L; "Parked:"; "parked"), unthreaded($L)
    else
    sect("Running:"; [.running[] | "r\(.job) [\(if .started_at != "" then .started_at else "--:--" end)] \(.title)\(tasknote)" + ctx]),
    sect("Next:"; [.next[] | "\(.ref) \(.text)" + ctx]),
    sect("Parked:"; [.parked[] | .id + (if .title then " " + .title else "" end) + ctx])
    end),
    (if ($az | length) == 0 then empty else sect("Authorization:"; [$az[] | "  " + .key + ": " + .value]) end),
    (if $dec != "" then $dec + "\n" else empty end),
    "Ledger: " + $md'
}

# $1 file or "-" (stdin). Refs count only when they open a line (after list/bold markers), so prose is ignored.
ledger-check() {
  local src="${1:-}" draft want got missing extra rc=0
  [[ -n "$src" ]] || { echo "usage: ledger.sh check <replyfile|->" >&2; return 2; }
  if [[ "$src" == "-" ]]; then draft=$(cat); else [[ -r "$src" ]] || { echo "ledger: cannot read $src" >&2; return 2; }; draft=$(<"$src"); fi
  # Threaded ledger: every running job stays listed (under its thread), a Next or parked item owned by a thread (old ref aliased) is
  # covered by the thread's block, and each open/waiting/parked thread must appear as a "thread <slug>" line. Old refs that resolve
  # (an item, a job, or an alias) are never EXTRA.
  want=$(ledger-read | jq -r '. as $L | [(.running[] | "r\(.job)"), (.next[] | select(.ref as $r | $L.aliases[$r] == null) | .ref),
    (.parked[] | select(.id as $r | $L.aliases[$r] == null) | .id)] | .[]' | sort -u)
  local known; known=$(ledger-read | jq -r '[(.running[] | "r\(.job)"), (.next[] | .ref), (.parked[] | .id), (.aliases | keys[])] | .[]' | sort -u)
  local twant tgot; twant=$(ledger-read | jq -r '.threads[] | select(.state != "closed") | .slug' | sort -u)
  tgot=$(printf '%s\n' "$draft" | sed -nE 's/^[[:space:]]*([-*+]|[0-9]+[.)])?[[:space:]]*[*_]*thread[[:space:]]+([a-z0-9][a-z0-9._-]*)[[:space:]]+\[(open|waiting-on-you|parked|closed)\].*$/\2/p' | sort -u)
  got=$(printf '%s\n' "$draft" | sed -nE 's/^[[:space:]]*([-*+]|[0-9]+[.)])?[[:space:]]*[*_]*([rnk][0-9]{1,9})([^0-9A-Za-z].*)?$/\2/p' \
    | sed -E 's/^([rnk])0+([0-9])/\1\2/' | sort -u)
  missing=$(comm -23 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed '/^$/d')
  extra=$(comm -13 <(printf '%s\n' "$known") <(printf '%s\n' "$got") | sed '/^$/d')
  local tmiss textra
  tmiss=$(comm -23 <(printf '%s\n' "$twant") <(printf '%s\n' "$tgot") | sed '/^$/d')
  textra=$(comm -13 <(printf '%s\n' "$twant") <(printf '%s\n' "$tgot") | sed '/^$/d')
  [[ -z "$tmiss" ]] || { while read -r r; do echo "MISSING thread $r (in ledger, not in reply)"; done <<<"$tmiss"; rc=1; }
  [[ -z "$textra" ]] || { while read -r r; do echo "EXTRA thread $r (in reply, not an open thread in the ledger)"; done <<<"$textra"; rc=1; }
  local nobrief; nobrief=$(ledger-read | jq -r '.threads[] | select(.state != "closed" and .briefing == "") | .slug')
  [[ -z "$nobrief" ]] || { while read -r r; do echo "NO-BRIEFING thread $r (briefing file is required: thread set $r --context <abs path>)"; done <<<"$nobrief"; rc=1; }
  [[ -z "$missing" ]] || { while read -r r; do echo "MISSING $r (in ledger, not in reply)"; done <<<"$missing"; rc=1; }
  local nocx; nocx=$(ledger-read | jq -r '[(.running[] | select(.context == "") | "r\(.job)"), (.next[] | select(.context == "") | .ref),
    (.parked[] | select(.context == "") | .id)] | .[]')
  [[ -z "$nocx" ]] || { while read -r r; do echo "NO-CONTEXT $r (context file is required)"; done <<<"$nocx"; rc=1; }
  local notask; notask=$(ledger-read | jq -r "$LEDGER_JQ_TASK"'.running[] | select(untasked) | "r\(.job)"')
  [[ -z "$notask" ]] || { while read -r r; do echo "NO-TASK $r (repo-changing job needs --task T<id> or --no-task \"<reason>\" on ledger.sh start)"; done <<<"$notask"; rc=1; }
  [[ -z "$extra" ]] || { while read -r r; do echo "EXTRA $r (in reply, not in ledger)"; done <<<"$extra"; rc=1; }
  local bad; bad=$(decisions-malformed)
  [[ -z "$bad" ]] || { printf '%s\n' "$bad"; rc=1; }
  return $rc
}

ledger-hm() { [[ "${1:-}" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { echo "ledger: time must be HH:MM (24h): ${1:-}" >&2; return 2; }; }

ledger-sha() { { shasum -a 256 "$1" 2>/dev/null || sha256sum "$1" 2>/dev/null; } | cut -d' ' -f1; }

ledger-prompt-dir() { printf '%s/ccxp-prompts' "$(dirname "$(ledger-file)")"; }

# True when $1 looks like it holds a credential (prompt saving and the decisions log share this check).
ledger-secret-like() {
  printf '%s' "${1:-}" | grep -Eq 'gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|(^|[^A-Za-z0-9_-])sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|xox[abpr]-[A-Za-z0-9-]{10,}|BEGIN [A-Z ]*PRIVATE KEY'
}

# Save stdin as the job prompt for job $1; prints the path. Refuses text that looks like a credential.
ledger-save-prompt() {
  local d f text; d=$(ledger-prompt-dir); f="$d/$1.md"
  text=$(head -c 200000)
  [[ -n "$text" ]] || { echo "ledger: empty prompt on stdin" >&2; return 2; }
  if ledger-secret-like "$text"; then
    echo "ledger: prompt looks like it holds a credential; not saved" >&2; return 2
  fi
  mkdir -p "$d" && chmod 700 "$d" 2>/dev/null
  ( umask 077; printf '%s\n' "$text" > "$f" ) || return 1
  chmod 600 "$f" 2>/dev/null
  printf '%s' "$f"
}

# ---- Decisions log: ccxp-decisions.json (+ rendered .md, + archive) next to the ledger ----

decisions-file() {
  printf '%s' "${CCXP_DECISIONS_FILE:-$(dirname "$(ledger-file)")/ccxp-decisions.json}"
}

decisions-md-file() { local f; f=$(decisions-file); printf '%s.md' "${f%.json}"; }

decisions-archive-file() { local f; f=$(decisions-file); printf '%s-archive.json' "${f%.json}"; }

DECISIONS_EMPTY='{"schema":1,"counter":0,"decisions":[]}'

# $1 text, $2 max chars, $3 label: strip control chars; reject (not cut) over-long or credential-like text.
ledger-bounded() {
  local t n; t=$(printf '%s' "${1:-}" | tr -d '\000-\037\177')
  n=$(printf '%s' "$t" | jq -Rrs 'length')
  [[ "$n" -le "$2" ]] || { echo "ledger: $3 is $n chars, max $2" >&2; return 2; }
  ledger-secret-like "$t" && { echo "ledger: $3 looks like it holds a credential; not saved" >&2; return 2; }
  printf '%s' "$t"
}

# Current decisions, normalized; defaults when missing. Entries without a d<n> ref and text are dropped
# (`check` reports them); the counter is never below the highest ref present.
decisions-read() {
  local f out; f=$(decisions-file)
  out=$(jq -c --arg P "${CCXP_PROFILE_DIR:-}" "$LEDGER_JQ_PATHS"'if type == "object" then . else {} end
    | [(.decisions // [])[] | select(type == "object" and (.ref | strings | test("^d[0-9]{1,9}$")) and (.text | strings | length > 0))
       | {ref, text, quote: (.quote | strings // ""), scope: (.scope | strings // "global"), context: (.context | strings // ""),
          source: (.source | strings // ""), added_at: (.added_at | strings // ""),
          status: (if (.status | strings // "active") | IN("active", "superseded", "retired") then .status // "active" else "active" end),
          enforced_by: (.enforced_by | strings // ""), superseded_by: (.superseded_by | strings // ""), reason: (.reason | strings // ""), closed_at: (.closed_at | strings // "")}] as $d
    | {schema: 1, updated_at: (.updated_at | strings // ""),
       counter: ([(.counter | numbers // 0)] + [$d[].ref[1:] | tonumber] | max), decisions: $d}
    | mp(xp)' "$f" 2>/dev/null) || out=""
  printf '%s' "${out:-$DECISIONS_EMPTY}"
}

# Write $1 (JSON) to file $2 atomically, mode 600.
decisions-write() {
  local tmp; tmp=$(mktemp "$2.XXXXXX") || return 1
  printf '%s\n' "$1" > "$tmp" && chmod 600 "$tmp" 2>/dev/null && mv "$tmp" "$2" && return 0
  unlink "$tmp" 2>/dev/null; return 1
}

# Past 200 entries, retired/superseded ones closed over 90 days ago move to the archive file. $1 JSON; prints JSON.
decisions-archive() {
  local cur="$1" cutoff moved af arch
  [[ "$(jq '.decisions | length' <<<"$cur")" -gt 200 ]] || { printf '%s' "$cur"; return 0; }
  cutoff=$(date -u -d '90 days ago' +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-90d +%Y-%m-%dT%H:%M:%SZ)
  moved=$(jq -c --arg c "$cutoff" '[.decisions[] | select(.status != "active" and .closed_at != "" and .closed_at < $c)]' <<<"$cur")
  [[ "$moved" != "[]" ]] || { printf '%s' "$cur"; return 0; }
  # the archive file holds the stored (collapsed) form, like the main file
  local movedstore
  movedstore=$(jq -c --arg P "${CCXP_PROFILE_DIR:-}" "${LEDGER_JQ_PATHS}{decisions: .} | mp(cp) | .decisions" <<<"$moved") || movedstore="$moved"
  af=$(decisions-archive-file)
  if [[ -e "$af" ]] && ! jq -e 'type == "object" and ((.schema | numbers // 1) <= 1) and ((.decisions // []) | type) == "array" and all((.decisions // [])[]; type == "object")' "$af" >/dev/null 2>&1; then
    echo "ledger: $af is not a valid archive; skipping archiving (fix or move it aside)" >&2
    printf '%s' "$cur"; return 0
  fi
  arch=$(jq -c --argjson m "$movedstore" 'if type == "object" then . else {} end | {schema: 1, decisions: ((.decisions // []) + $m)}' "$af" 2>/dev/null) \
    || arch=$(jq -nc --argjson m "$movedstore" '{schema: 1, decisions: $m}')
  decisions-write "$arch" "$af" || { printf '%s' "$cur"; return 0; }
  jq -c --argjson m "$moved" '.decisions |= map(select(.ref as $r | ($m | map(.ref) | index($r)) == null))' <<<"$cur"
}

# $1 jq filter over the normalized decisions; remaining args are jq args. Sets DECISIONS_LAST.
# The read-modify-write runs under a lock file (<file>.lock; waits up to ~10s, a lock older than 60s is stale).
decisions-update() { ledger-with-lock "$(decisions-file).lock" decisions-update-locked "$@"; }

# $1 lock file, then a command: run it under an exclusive lock (waits up to ~10s, a lock older than 60s is stale).
# Lock mechanics live in _session/lock.sh (an atomic noclobber lock file; never mkdir, see there).
ledger-with-lock() {
  local lock="$1" rc; shift
  lock_acquire "$lock" 60 100 0.1 || { echo "ledger: could not lock $lock" >&2; return 1; }
  "$@"; rc=$?
  lock_release "$lock"
  return $rc
}

decisions-update-locked() {
  local filter="$1"; shift
  local f cur new
  f=$(decisions-file)
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 1
  if [[ -s "$f" ]]; then
    jq -e 'type == "object"' "$f" >/dev/null 2>&1 \
      || { echo "ledger: $f is not valid JSON; not overwriting it (fix or move it aside)" >&2; return 1; }
    jq -e '(.schema | numbers // 1) > 1' "$f" >/dev/null 2>&1 \
      && { echo "ledger: $f has a newer schema than this script (1); not writing" >&2; return 1; }
  fi
  local bad; bad=$(decisions-malformed)
  [[ -z "$bad" ]] || { printf '%s\n' "$bad" >&2; echo "ledger: $f has malformed entries; not writing (fix the file, then retry)" >&2; return 1; }
  cur=$(decisions-read)
  new=$(printf '%s' "$cur" | jq -c "$@" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$filter | .schema = 1 | .updated_at = \$now" 2>/dev/null) || return 1
  new=$(decisions-archive "$new")
  decisions-write "$(jq -c --arg P "${CCXP_PROFILE_DIR:-}" "${LEDGER_JQ_PATHS}mp(cp)" <<<"$new")" "$f" || return 1
  DECISIONS_LAST="$new"
  decisions-render-file
}

# Rewrite ccxp-decisions.md from the current file (no file, nothing to render). Best-effort.
decisions-render-file() {
  local f md tmp; f=$(decisions-file); [[ -f "$f" ]] || return 0
  md=$(decisions-md-file)
  tmp=$(mktemp "$md.XXXXXX") || return 0
  if decisions-read | jq -r --arg md "$md" '
      def enc: split("/") | map(@uri) | join("/");
      def day: .added_at[0:10];
      def item: "- " + .ref + " [" + day + "] " + .text
        + (if .quote != "" then "\n  quote: \"" + .quote + "\"" else "" end)
        + (if .context != "" then "\n  file://" + (.context | enc) else "" end)
        + (if .enforced_by != "" then "\n  enforced-by: " + .enforced_by else "" end);
      def num: .ref[1:] | tonumber;
      [.decisions[] | select(.status == "active")] as $act
      | [.decisions[] | select(.status != "active")] as $old
      | "# CCXP decisions\n\nUpdated: " + .updated_at + "\n\nDecisions: file://" + ($md | enc) + "\n\n"
        + "## Active (" + ($act | length | tostring) + ")\n"
        + (if ($act | length) == 0 then "- none\n" else
            ([$act[].scope] | unique | map(
              . as $s | "\n### " + $s + "\n" + ([$act[] | select(.scope == $s)] | sort_by(-num) | map(item) | join("\n")) + "\n") | join(""))
          end)
        + "\n## Superseded / retired (" + ($old | length | tostring) + ")\n"
        + (if ($old | length) == 0 then "- none\n" else
            ([$old | sort_by(-num)[] | "- " + .ref + " [" + day + "] " + .text + " - "
              + (if .status == "superseded" then "superseded by " + .superseded_by else "retired" + (if .reason != "" then ": " + .reason else "" end) end)
              + " (" + .closed_at[0:10] + ")"] | join("\n")) + "\n" end)' > "$tmp" 2>/dev/null; then
    chmod 600 "$tmp" 2>/dev/null
    mv "$tmp" "$md" 2>/dev/null || unlink "$tmp" 2>/dev/null
  else
    unlink "$tmp" 2>/dev/null
  fi
  return 0
}

# "Decisions: N active (latest: d4 text)" + the .md path; empty when there is no active decision.
decisions-summary() {
  local f md; f=$(decisions-file); [[ -f "$f" ]] || return 0
  md=$(decisions-md-file); [[ "$md" == /* ]] || md="$(pwd)/$md"
  decisions-read | jq -r --arg md "$md" '
    [.decisions[] | select(.status == "active")] as $a
    | if ($a | length) == 0 then empty else
        "Decisions: \($a | length) active (latest: \($a | max_by(.ref[1:] | tonumber) | .ref + " " + (.text | if length > 100 then .[0:100] + "..." else . end)))\n  " + $md
      end'
}

# d3 / D3 / 3 -> d3
decisions-id() {
  local n="${1:-}"; n="${n#[dD]}"
  ledger-int "$n" || return 2
  printf 'd%s' "$((10#$n))"
}

# Lines that make `check` fail: entries the reader would drop, duplicate refs, bad status.
decisions-malformed() {
  local f; f=$(decisions-file); [[ -s "$f" ]] || return 0
  jq -r 'if type != "object" then "MALFORMED decisions file (not a JSON object)"
    elif ((.decisions // []) | type) != "array" then "MALFORMED decisions is not an array" else
      ((.decisions // []) | to_entries[]
        | select((.value | type != "object") or ((.value.ref | strings | test("^d[0-9]{1,9}$")) | not)
                 or ((.value.text | strings | length) == 0)
                 or ((.value.status // "active") | IN("active", "superseded", "retired") | not))
        | "MALFORMED decision entry #\(.key) (needs a d<n> ref, text and a valid status)"),
      ([(.decisions // [])[] | select(type == "object") | .ref] | group_by(.) | map(select(length > 1) | "MALFORMED duplicate decision ref \(.[0])")[])
    end' "$f" 2>/dev/null || echo "MALFORMED decisions file (not valid JSON)"
}

# Plain-text view of one entry (JSON on stdin).
decisions-entry-text() {
  jq -r '"\(.ref) [\(.added_at[0:10])] \(.scope): \(.text)"
    + (if .status != "active" then "\n  status: \(.status)" + (if .superseded_by != "" then " by \(.superseded_by)" else "" end)
        + (if .reason != "" then " (\(.reason))" else "" end) + (if .closed_at != "" then " on \(.closed_at[0:10])" else "" end) else "" end)
    + (if .quote != "" then "\n  quote: \"\(.quote)\"" else "" end)
    + (if .context != "" then "\n  context: \(.context)" else "" end)
    + (if .source != "" then "\n  source: \(.source)" else "" end)
    + (if .enforced_by != "" then "\n  enforced-by: \(.enforced_by)" else "" end)'
}

# $1 ref; prints status ("" when unknown)
decisions-status() { decisions-read | jq -r --arg r "$1" '[.decisions[] | select(.ref == $r) | .status][0] // ""'; }

# The --context path (CTX) must not look like a credential.
decisions-ctx-ok() {
  ledger-secret-like "$CTX" && { echo "ledger: --context looks like it holds a credential; not saved" >&2; return 1; }
  return 0
}

# Error for a ref that is not in the live file: archived entries are read-only history.
decisions-missing() {
  if jq -e --arg r "$1" '.decisions[]? | select(.ref == $r)' "$(decisions-archive-file)" >/dev/null 2>&1; then
    echo "ledger: $1 is archived (closed history); nothing to change" >&2
  else
    echo "ledger: no decision $1" >&2
  fi
}

# ---- Decision review: deterministic, token-free checks over the active decisions ----
# Overlap = shared meaningful words (stopword-filtered); stale = gone context file, a past date next to a
# "retire this decision/once/after/until" phrase, or old with no source; contradiction = opposite polarity or a
# different number for the same unit word between two overlapping decisions. Flags only; never decides.
DECISIONS_REVIEW_JQ=$(cat <<'JQ'
def stopwords: ["the","and","for","are","but","not","with","this","that","from","have","has","had","was","were","will","would","should","shall","can","could","may","its","our","you","your","all","any","use","used","using","when","then","than","into","onto","out","off","per","via","also","just","only","each","every","before","after","once","until","unless","never","always","must","dont","does","doing","done","being","been","they","them","their","there","here","what","which","who","how","why","where","about","over","under","too","very","more","most","some","such","own","same","other","new","one","two","get","got","let","make","made","need","needs","want","wants","like","allowed","forbidden","permitted","required","yes","repo","decision","decisions","owner","rule","rules","retire"];
(stopwords | map({(.): true}) | add) as $S
| def words: ascii_downcase | [match("[a-z0-9]+"; "g").string] | map(select(length >= 3 and ($S[.] | not))) | unique;
def inter($a; $b): $a | map(select(. as $x | any($b[]; . == $x)));
def compat($a; $b): $a == $b or $a == "global" or $b == "global";
def norm: ascii_downcase | gsub("must not"; "never") | gsub("(not|never|n.t) +(be +)?(allowed|permitted|ok|okay)"; "forbidden")
  | gsub("off[- ]limits"; "forbidden") | gsub("do not|don.t|dont"; "never");
def pol: norm as $n
  | ($n | test("\\b(never|not|no|forbidden|ban|banned|avoid|disallow|disallowed|prohibited|without)\\b")) as $neg
  | ($n | test("\\b(always|must|yes|allowed|permitted|required|require|requires|mandatory)\\b")) as $pos
  | if $neg and ($pos | not) then -1 elif $pos and ($neg | not) then 1 else 0 end;
def nums: [match("([0-9]+(?:\\.[0-9]+)?) *([a-z]{3,})"; "g").captures | {n: .[0].string, u: .[1].string}] | map(select(.u as $u | $S[$u] | not));
def clash($a; $b):
  if ($a.pol * $b.pol) == -1 then "opposite wording: never/not/forbidden vs always/must/allowed"
  else ([($a.nums[] as $x | $b.nums[] as $y | select($x.u == $y.u and ($x.n | tonumber) != ($y.n | tonumber)) | "different number for \"\($x.u)\": \($x.n) vs \($y.n)")] | .[0]) end;
(now - ($grace * 86400) | strftime("%Y-%m-%d")) as $cut
| def stale($e): ($e.text + " " + $e.quote) as $t | [
    (if any($missing[]; . == $e.ref) then "context file is gone: \($e.context)" else empty end),
    (if ($t | test("retire this decision|\\bonce\\b|\\bafter\\b|\\buntil\\b"; "i")) and ([$t | match("[0-9]{4}-[0-9]{2}-[0-9]{2}"; "g").string] | any(. < $cut))
       then "its retire/once/after condition names a date that has passed" else empty end),
    (if $e.source == "" and (try (((now - ($e.added_at | fromdateiso8601)) / 86400) > $maxage) catch false)
       then "older than \($maxage) days with no source" else empty end)];
[.decisions[] | select(.status == "active")] as $act0
| ($act0 | map(select($scope == "" or .scope == $scope))
    | map(. + {w: (.text + " " + .quote | words), pol: (.text | pol), nums: (.text | ascii_downcase | nums)})) as $E
| def pair($a; $b): inter($a.w; $b.w) as $sh | select(compat($a.scope; $b.scope) and ($sh | length) >= 2)
    | {a: $a.ref, b: $b.ref, score: ($sh | length), shared: $sh, clash: clash($a; $b)};
if $mode == "add" then
  ($E | map(select(.ref == $newref)) | .[0]) as $n
  | ($E | map(select(.ref != $newref))) as $o
  | ([$o[] | . as $x | pair($n; $x) | {ref: $x.ref, scope: $x.scope, text: $x.text, score, shared, clash}] | sort_by(-.score)) as $rel
  | {others: ($o | length),
     related: ($rel | map(del(.clash)) | .[0:5]),
     stale: [$o[] | . as $x | stale($x) as $r | select($r | length > 0) | {ref, text, reasons: $r}],
     contradictions: [$rel[] | select(.clash != null) | {a: $newref, b: .ref, reason: .clash}]}
else
  ([range(0; $E | length) as $i | range($i + 1; $E | length) as $j | pair($E[$i]; $E[$j])]) as $pairs
  | {others: ($E | length),
     overlaps: ($pairs | map(del(.clash))),
     groups: ((reduce $pairs[] as $p ([]; . as $g
        | ([$g[] | select(any(.[]; . == $p.a or . == $p.b))]) as $hit
        | ([$g[] | select(any(.[]; . == $p.a or . == $p.b) | not)]) + [([$hit[][]] + [$p.a, $p.b] | unique)]))
       | map(. as $refs | {refs: $refs, shared: ([$pairs[] | . as $p | select(any($refs[]; . == $p.a)) | .shared[]] | unique)})),
     stale: [$E[] | . as $x | stale($x) as $r | select($r | length > 0) | {ref, text, reasons: $r}],
     contradictions: [$pairs[] | select(.clash != null) | {a, b, reason: .clash}]}
end
JQ
)

# Refs of active decisions whose --context file no longer exists, as a JSON array.
decisions-missing-ctx() {
  local r c out=""
  while IFS=$'\t' read -r r c; do [[ -e "$c" ]] || out+="$r"$'\n'; done \
    < <(decisions-read | jq -r '.decisions[] | select(.status == "active" and .context != "") | [.ref, .context] | @tsv')
  printf '%s' "$out" | jq -Rsc 'split("\n") | map(select(. != ""))'
}

# $1 mode (add|all), $2 new ref (add), $3 scope filter ("" = none); prints the review JSON.
decisions-review-json() {
  local age="${CCXP_DECISIONS_MAX_AGE_DAYS:-90}" grace="${CCXP_DECISIONS_DATE_GRACE_DAYS:-7}"
  [[ "$age" =~ ^[0-9]{1,5}$ ]] || age=90; [[ "$grace" =~ ^[0-9]{1,5}$ ]] || grace=7
  decisions-read | jq -c --arg mode "$1" --arg newref "${2:-}" --arg scope "${3:-}" --argjson maxage "$age" --argjson grace "$grace" \
    --argjson missing "$(decisions-missing-ctx)" "$DECISIONS_REVIEW_JQ"
}

DECISIONS_REVIEW_LINE='Review these with the owner: retire stale ones, consolidate overlaps via `decision supersede`, and raise any contradiction before acting.'

# $1 review JSON (add mode), $2 new ref: the block printed after `decision add|supersede` (stderr). Nothing when no other decision is active.
decisions-review-block() {
  local j="$1" n
  n=$(jq -r '.others' <<<"$j") || return 0
  [[ "$n" =~ ^[0-9]+$ && "$n" -gt 0 ]] || return 0
  jq -r --arg new "$2" '
    "Review existing decisions (new \($new); \(.others) other active):",
    (if (.related | length) > 0 then "  related active decisions:" else empty end),
    (.related[] | "    \(.ref) [\(.scope)] shares \(.score) words (\(.shared | join(", "))): \(.text[0:100])"),
    (if (.stale | length) > 0 then "  possibly stale:" else empty end),
    (.stale[] | "    \(.ref): \(.reasons | join("; ")) -- \(.text[0:100])"),
    (.contradictions[] | "  possible contradiction: review \(.a) vs \(.b) (\(.reason))"),
    (if (.related | length) + (.stale | length) + (.contradictions | length) == 0 then "  nothing flagged" else empty end)' <<<"$j" >&2
  printf '%s\n' "$DECISIONS_REVIEW_LINE" >&2
}

# $1 review JSON (all mode): the text view of `decision review`.
decisions-review-text() {
  jq -r --arg line "$DECISIONS_REVIEW_LINE" '
    "Decision review (\(.others) active):",
    (if (.groups | length) > 0 then "  overlap groups:" else empty end),
    (.groups[] | "    \(.refs | join(", ")) (shared: \(.shared | join(", ")))"),
    (if (.stale | length) > 0 then "  possibly stale:" else empty end),
    (.stale[] | "    \(.ref): \(.reasons | join("; ")) -- \(.text[0:100])"),
    (.contradictions[] | "  possible contradiction: review \(.a) vs \(.b) (\(.reason))"),
    (if (.groups | length) + (.stale | length) + (.contradictions | length) == 0 then "  nothing flagged" else $line end)' <<<"$1"
}

# After add/supersede: the review block for the new entry (DECISIONS_LAST), on stderr; never fails the caller.
decisions-review-after() {
  local ref rj; ref=$(jq -r '.decisions[-1].ref' <<<"$DECISIONS_LAST")
  rj=$(decisions-review-json add "$ref" "") || return 0
  decisions-review-block "$rj" "$ref" || true
  return 0
}

# decision add|supersede|retire|list|show ...
# d85: a decision that names one task belongs in that task file's design section; warn (never refuse).
decisions-task-warn() {
  local t; t=$(printf '%s' "$1" | grep -oE 'T[0-9]{8}-[0-9]{6}' | head -1 || true)
  [[ -z "$t" ]] || echo "ledger: note: this text names $t; a decision that belongs to one task goes in that task file's design section (dev/TODO/$t-*.md), the log holds only cross-task standing rules (d85). Recorded anyway." >&2
  return 0
}

ledger-decision() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    add)
      ledger-args "$@" || return 2
      local text; text=$(ledger-bounded "${POS[0]:-}" 400 "decision text") || return 2
      [[ -n "$text" ]] || { echo "ledger: empty decision text" >&2; return 2; }
      decisions-ctx-ok || return 2
      decisions-task-warn "$text"
      decisions-update '.counter += 1 | .decisions += [{ref: ("d" + (.counter | tostring)), text: $t, quote: $q, scope: $s,
          context: $c, source: $src, enforced_by: $enf, added_at: $now, status: "active", superseded_by: "", reason: "", closed_at: ""}]' \
        --arg t "$text" --arg q "$QUOTE" --arg s "${SCOPE:-global}" --arg c "$CTX" --arg src "$SRC" --arg enf "$ENF" || return 1
      jq -r '.decisions[-1].ref' <<<"$DECISIONS_LAST"
      decisions-review-after ;;
    supersede)
      ledger-args "$@" || return 2
      local r st text; r=$(decisions-id "${POS[0]:-}") || return 2
      text=$(ledger-bounded "${POS[1]:-}" 400 "decision text") || return 2
      [[ -n "$text" ]] || { echo "ledger: empty decision text" >&2; return 2; }
      decisions-ctx-ok || return 2
      decisions-task-warn "$text"
      st=$(decisions-status "$r")
      [[ -n "$st" ]] || { decisions-missing "$r"; return 1; }
      [[ "$st" == active ]] || { echo "ledger: $r is already $st" >&2; return 1; }
      decisions-update '(.decisions | map(select(.ref == $r)) | .[0]) as $old | (.counter += 1) | ("d" + (.counter | tostring)) as $new
        | .decisions |= map(if .ref == $r then .status = "superseded" | .superseded_by = $new | .closed_at = $now else . end)
        | .decisions += [{ref: $new, text: $t, quote: $q, scope: (if $hs then $s else $old.scope end),
            context: $c, source: $src, enforced_by: $enf, added_at: $now, status: "active", superseded_by: "", reason: "", closed_at: ""}]' \
        --arg r "$r" --arg t "$text" --arg q "$QUOTE" --arg s "$SCOPE" --argjson hs "$HAVE_SCOPE" --arg c "$CTX" --arg src "$SRC" --arg enf "$ENF" || return 1
      jq -r '.decisions[-1].ref' <<<"$DECISIONS_LAST"
      decisions-review-after ;;
    enforce) # enforce <ref> [<path or task id>]: record (or, with no target, clear) what enforces the decision
      ledger-args "$@" || return 2
      local r st tgt; r=$(decisions-id "${POS[0]:-}") || return 2
      tgt=$(ledger-bounded "${POS[1]:-${ENF}}" 200 "enforced-by") || return 2
      st=$(decisions-status "$r")
      [[ -n "$st" ]] || { decisions-missing "$r"; return 1; }
      [[ "$st" == active ]] || { echo "ledger: $r is already $st" >&2; return 1; }
      decisions-update '.decisions |= map(if .ref == $r then .enforced_by = $e else . end)' --arg r "$r" --arg e "$tgt" || return 1
      printf '%s\n' "$r" ;;
    review)
      ledger-args "$@" || return 2
      local rj; rj=$(decisions-review-json all "" "$SCOPE") || { echo "ledger: decision review failed" >&2; return 1; }
      if [[ "$JSON" == true ]]; then jq -c 'del(.others)' <<<"$rj"; else decisions-review-text "$rj"; fi ;;
    retire)
      ledger-args "$@" || return 2
      local r st reason; r=$(decisions-id "${POS[0]:-}") || return 2
      reason=$(ledger-bounded "${POS[1]:-}" 200 "reason") || return 2
      st=$(decisions-status "$r")
      [[ -n "$st" ]] || { decisions-missing "$r"; return 1; }
      [[ "$st" == active ]] || { echo "ledger: $r is already $st" >&2; return 1; }
      decisions-update '.decisions |= map(if .ref == $r then .status = "retired" | .reason = $why | .closed_at = $now else . end)' \
        --arg r "$r" --arg why "$reason" || return 1
      printf '%s\n' "$r" ;;
    list)
      ledger-args "$@" || return 2
      local rows
      rows=$(decisions-read | jq -c --argjson all "$ALL" --arg s "$SCOPE" --argjson hs "$HAVE_SCOPE" \
        '[.decisions[] | select($all or .status == "active") | select(($hs | not) or .scope == $s)] | sort_by(-(.ref[1:] | tonumber))')
      if [[ "$JSON" == true ]]; then printf '%s\n' "$rows"; return 0; fi
      [[ "$rows" != "[]" ]] || { echo "no decisions"; return 0; }
      jq -c '.[]' <<<"$rows" | while IFS= read -r row; do decisions-entry-text <<<"$row"; done ;;
    show)
      local r st f; r=$(decisions-id "${1:-}") || return 2
      st=$(decisions-status "$r")
      if [[ -n "$st" ]]; then
        decisions-read | jq -c --arg r "$r" '.decisions[] | select(.ref == $r)' | decisions-entry-text
      elif f=$(decisions-archive-file) && jq -e --arg r "$r" '.decisions[]? | select(.ref == $r)' "$f" >/dev/null 2>&1; then
        echo "(archived)"
        jq -c --arg r "$r" --arg P "${CCXP_PROFILE_DIR:-}" "${LEDGER_JQ_PATHS}"'.decisions[] | select(.ref == $r) | .context |= xp' "$f" | decisions-entry-text
      else
        echo "ledger: no decision $r" >&2; return 1
      fi ;;
    *) echo "usage: ledger.sh decision add <text> [--quote q] [--scope global|repo:<name>] [--context <abs path>] [--source s] [--enforced-by <path|T id>] | supersede <ref> <text> [same options] | enforce <ref> [<path or task id>] | retire <ref> [reason] | list [--all] [--scope s] [--json] | show <ref> | review [--scope s] [--json]" >&2; return 2 ;;
  esac
}

# ---- Authorization list: ccxp-authz.json next to the ledger. Unknown or unlisted keys are NO (ask). ----

authz-file() {
  printf '%s' "${CCXP_AUTHZ_FILE:-$(dirname "$(ledger-file)")/ccxp-authz.json}"
}

# Known capability keys, in display order: key<TAB>note. Everything ships as no.
AUTHZ_KNOWN="customer_visible_posts	posts customers can see (issue/PR comments, announcements, release notes)
tagging	git tags and releases
pushing_artifacts	registries, promote and publish
github_issues_update_close	update or close GitHub issues
gitlab_issues_update_close	update or close GitLab issues
delete_data	delete data with no recoverable copy
secret_handling	create, rotate, read or move secrets
spend_money	anything that costs money
third_party_messages	email or DM to a third party
admin_or_bypass	admin actions, branch-protection bypass
install_software_outside_repo	install software outside the repo
owner_accounts_credentials	use the owner's accounts or credentials
unlisted_other	anything not listed above"

authz-entries() {
  local f; f=$(authz-file)
  jq -c 'if type == "object" and (.entries | type) == "object" then .entries else {} end
    | with_entries(select(.value | type == "object") | .value |= {value: (if .value == "yes" then "yes" else "no" end),
        note: (.note | strings // ""), quote: (.quote | strings // ""), date: (.date | strings // "")})' "$f" 2>/dev/null || printf '{}'
}

# Effective list as a JSON array [{key,value,note,quote,date}]: known keys first (default no), then extras.
authz-effective() {
  local known e; known=$(printf '%s\n' "$AUTHZ_KNOWN" | jq -Rn '[inputs | split("\t") | {key: .[0], note: .[1]}]')
  e=$(authz-entries); [[ -n "$e" ]] || e='{}'
  jq -nc --argjson k "$known" --argjson e "$e" '
    ([$k[] | .key]) as $names
    | [$k[] | . as $d | ($e[$d.key] // {}) | {key: $d.key, value: (.value // "no"), note: (if (.note // "") != "" then .note else $d.note end),
        quote: (.quote // ""), date: (.date // "")}]
      + [$e | to_entries[] | select(.key as $n | $names | index($n) | not) | {key, value: .value.value, note: .value.note, quote: .value.quote, date: .value.date}]'
}

# Same, but [] when no authz file exists yet (keeps replies unchanged for users who never set one).
authz-effective-if-file() {
  [[ -f "$(authz-file)" ]] && authz-effective || printf '[]'
}

authz-update() {
  local f tmp; f=$(authz-file)
  if [[ -s "$f" ]]; then
    jq -e 'type == "object"' "$f" >/dev/null 2>&1 \
      || { echo "ledger: $f is not valid JSON; not overwriting it (fix or move it aside)" >&2; return 1; }
    jq -e '(.schema | numbers // 1) > 1' "$f" >/dev/null 2>&1 \
      && { echo "ledger: $f has a newer schema than this script (1); not writing" >&2; return 1; }
  fi
  tmp=$(jq -nc --argjson e "$(authz-entries)" --arg k "$1" --arg v "$2" --arg q "$3" --arg n "$4" --arg now "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema: 1, updated_at: $now, entries: ($e + {($k): {value: $v, note: $n, quote: $q, date: $now}})}') || return 1
  decisions-write "$tmp" "$f"
}

ledger-authz() {
  local sub="${1:-}"; shift || true
  case "$sub" in
    list)
      authz-effective | jq -r --argjson j "$([[ "${1:-}" == --json ]] && echo true || echo false)" \
        'if $j then tostring else .[] | [.key, .value, .note, .quote, .date[0:10]] | join("\t") end' ;;
    show)
      if [[ -z "${1:-}" ]]; then authz-effective; return; fi
      authz-effective | jq -r --arg k "$1" '([.[] | select(.key == $k) | .value][0]) // "no"' ;;
    set)
      ledger-args "$@" || return 2
      local k="${POS[0]:-}" v="${POS[1]:-}"
      [[ "$k" =~ ^[a-z][a-z0-9_]{1,63}$ ]] || { echo "ledger: authz key must be lower_snake_case: $k" >&2; return 2; }
      [[ "$v" == yes || "$v" == no ]] || { echo "ledger: authz value must be yes or no: $v" >&2; return 2; }
      [[ ! "$k" =~ ^[a-z][0-9]+(_.*)?$ ]] || { echo "ledger: authz key must not look like a ref: $k" >&2; return 2; }
      [[ "$v" == no || -n "${QUOTE//[[:space:]]/}" ]] || { echo "ledger: authz yes needs --quote \"<owner's words>\"" >&2; return 2; }
      ledger-with-lock "$(authz-file).lock" authz-update "$k" "$v" "$QUOTE" "$NOTE" || return 1
      ledger-render "$(ledger-read)"
      printf '%s: %s\n' "$k" "$v" ;;
    *) echo "usage: ledger.sh authz list [--json] | show [<key>] | set <key> yes|no [--quote <owner words>] [--note <text>]" >&2; return 2 ;;
  esac
}

# ---- context set: repoint the stored context path of a decision, Next/Done row, running job or parked item ----

# The directory context files must live in (same rule as agent-pairing/scripts/alerts-due.sh):
# CCXP_CONTEXT_DIR, else <profile dir>/ccxp-context. Prints nothing and fails when neither is known.
ledger-context-dir() {
  if [[ -n "${CCXP_CONTEXT_DIR:-}" ]]; then printf '%s' "$CCXP_CONTEXT_DIR"
  elif [[ -n "${CCXP_PROFILE_DIR:-}" ]]; then printf '%s/ccxp-context' "$CCXP_PROFILE_DIR"
  else return 1
  fi
}

# $1 path: succeed only for an absolute, plain (no . .. // components), at most 500 characters, control-free,
# credential-free path of an existing regular non-symlink file whose real directory is inside the real context dir.
# The checked string is exactly what gets stored. Exit 2 with a message otherwise.
ledger-context-check() {
  local p="${1:-}" dir real rdir n
  [[ -n "$p" && "$p" == /* ]] || { echo "ledger: context path must be an absolute path: $p" >&2; return 2; }
  [[ "$p" != *[[:cntrl:]]* ]] || { echo "ledger: context path has control characters" >&2; return 2; }
  n=$(printf '%s' "$p" | jq -Rrs 'length')
  [[ "$n" -le 500 ]] || { echo "ledger: context path is $n characters, at most 500" >&2; return 2; }
  case "$p/" in
    *//* | */./* | */../*) echo "ledger: context path must not contain ., .. or // components: $p" >&2; return 2 ;;
  esac
  ledger-secret-like "$p" && { echo "ledger: context path looks like it holds a credential; not saved" >&2; return 2; }
  [[ ! -L "$p" ]] || { echo "ledger: context path is a symlink: $p" >&2; return 2; }
  [[ -f "$p" ]] || { echo "ledger: context file does not exist: $p" >&2; return 2; }
  dir=$(ledger-context-dir) || { echo "ledger: cannot find the context dir (set CCXP_CONTEXT_DIR)" >&2; return 2; }
  real=$(cd -P "$dir" 2>/dev/null && pwd) || { echo "ledger: context dir does not exist: $dir" >&2; return 2; }
  rdir=$(cd -P "$(dirname "$p")" 2>/dev/null && pwd) || { echo "ledger: cannot resolve the directory of $p" >&2; return 2; }
  [[ "$rdir/" == "$real/"* ]] || { echo "ledger: context path must be inside $real: $p" >&2; return 2; }
}

# $1 id (d<n> | n<k> | i<k> | a<k> | r<n> | k<n>, case-insensitive), $2 abs path.
# Exit 2 usage / bad id form / bad path; exit 1 refused (unknown id, unreadable or newer-schema file, lock timeout).
# Decisions go through decisions-update (its lock file); ledger rows through ledger-update under <ledger>.lock, which only
# other `context set` calls take: start/finish/next/park stay unlocked (last write wins), so run a batch while the dispatcher is idle.
ledger-context-set() {
  local usage="usage: ledger.sh context set <d<n>|n<k>|r<n>|k<n>> <abs path>"
  [[ $# -eq 2 ]] || { echo "$usage" >&2; return 2; }
  local id p="$2" num
  id=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
  [[ "$id" =~ ^[dniarkDNIARK][0-9]{1,9}$ ]] || { echo "ledger: not an id (d<n>, n<k>, r<n> or k<n>): $1" >&2; return 2; }
  num=$((10#${id:1})); id="${id:0:1}$num"
  ledger-context-check "$p" || return 2
  local f bad filter
  case "${id:0:1}" in
    d)
      f=$(decisions-file)
      if [[ -s "$f" ]]; then
        jq -e 'type == "object"' "$f" >/dev/null 2>&1 \
          || { echo "ledger: $f is not valid JSON; not writing (fix or move it aside)" >&2; return 1; }
        jq -e '(.schema | numbers // 1) > 1' "$f" >/dev/null 2>&1 \
          && { echo "ledger: $f has a newer schema than this script (1); not writing" >&2; return 1; }
      fi
      bad=$(decisions-malformed)
      [[ -z "$bad" ]] || { printf '%s\n' "$bad" >&2; echo "ledger: $f has malformed entries; not writing (fix the file, then retry)" >&2; return 1; }
      [[ -n "$(decisions-status "$id")" ]] || { decisions-missing "$id"; return 1; }
      decisions-update 'if (.decisions | map(.ref) | index($r)) then .decisions |= map(if .ref == $r then .context = $c else . end)
                        else error("unknown ref") end' --arg r "$id" --arg c "$p" \
        || { echo "ledger: could not update $id" >&2; return 1; }
      ;;
    r)
      ledger-read | jq -e --argjson n "$num" '.running | map(.job) | index($n)' >/dev/null 2>&1 \
        || { echo "ledger: no running job $id" >&2; return 1; }
      filter='if (.running | map(.job) | index($n)) then .running |= map(if .job == $n then .context = $c else . end)
              else error("unknown id") end'
      ledger-with-lock "$(ledger-file).lock" ledger-update "$filter" --argjson n "$num" --arg c "$p" \
        || { echo "ledger: could not update $id" >&2; return 1; }
      ;;
    k)
      ledger-read | jq -e --arg i "$id" '.parked | map(.id) | index($i)' >/dev/null 2>&1 \
        || { echo "ledger: no parked item $id" >&2; return 1; }
      filter='if (.parked | map(.id) | index($i)) then .parked |= map(if .id == $i then .context = $c else . end)
              else error("unknown id") end'
      ledger-with-lock "$(ledger-file).lock" ledger-update "$filter" --arg i "$id" --arg c "$p" \
        || { echo "ledger: could not update $id" >&2; return 1; }
      ;;
    *)
      ledger-read | jq -e --arg i "$id" '[.next[], .done[] | select(.ref == $i)] | length > 0' >/dev/null 2>&1 \
        || { echo "ledger: no Next or Done row $id" >&2; return 1; }
      filter='if ([.next[], .done[] | select(.ref == $i)] | length) == 0 then error("unknown id")
              else (.next |= map(if .ref == $i then .context = $c else . end))
                   | (.done |= map(if .ref == $i then .context = $c else . end)) end'
      ledger-with-lock "$(ledger-file).lock" ledger-update "$filter" --arg i "$id" --arg c "$p" \
        || { echo "ledger: could not update $id" >&2; return 1; }
      ;;
  esac
  printf '%s: %s\n' "$id" "$p"
}

# ---- move: copy a thread, Next item or decision into another ledger, then close the source entry with a pointer ----
# ledger.sh move <ref> --to-ledger <path>. <ref> = n<k> (open Next item), d<n> (active decision) or a thread slug/alias.
# The target is written FIRST, by running this script against it (CCXP_LEDGER_FILE=<path>, its own counters, locks and sibling
# decisions file); the source is closed SECOND, so any failure on the target leaves the source open and unchanged.
# Closed source: Next -> Done row "moved to <path> as <ref>: <text>"; decision -> retired, reason names the new ref;
# thread -> state closed, title ends "[moved to <path>]" (its aliases keep resolving to it).
ledger-move() {
  local usage="usage: ledger.sh move <n<k>|d<n>|thread slug> --to-ledger <path>"
  local ref="" to="" self="${BASH_SOURCE[0]}"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --to-ledger) [[ $# -ge 2 && -n "$2" ]] || { echo "$usage" >&2; return 2; }; to="$2"; shift 2 ;;
      *) [[ -z "$ref" ]] || { echo "$usage" >&2; return 2; }; ref="$1"; shift ;;
    esac
  done
  [[ -n "$ref" && -n "$to" ]] || { echo "$usage" >&2; return 2; }
  [[ "$to" == /* ]] || to="$(pwd)/$to"
  [[ "$to" != *[[:cntrl:]]* ]] || { echo "ledger: --to-ledger path has control characters" >&2; return 2; }
  local src; src=$(ledger-file)
  [[ "$to" != "$src" ]] || { echo "ledger: --to-ledger is this ledger: $to" >&2; return 2; }
  [[ -e "$to" && -e "$src" && "$to" -ef "$src" ]] && { echo "ledger: --to-ledger is this ledger: $to" >&2; return 2; }
  # the target ledger runs as its own profile: its own ledger, decisions and profile dir
  local -a tgt=(env -u CCXP_DECISIONS_FILE "CCXP_LEDGER_FILE=$to" "CCXP_PROFILE_DIR=$(dirname "$to")" bash "$self")
  local low newref row
  low=$(printf '%s' "$ref" | tr 'A-Z' 'a-z')
  row=""
  if [[ "$low" =~ ^n[0-9]{1,9}$ ]]; then
    low="n$((10#${low:1}))"
    row=$(ledger-read | jq -c --arg r "$low" '.next[] | select(.ref == $r)')   # empty: an alias of a thread, or unknown
  fi
  if [[ -n "$row" ]]; then
    newref=$("${tgt[@]}" next add "$(jq -r .text <<<"$row")" --context "$(jq -r .context <<<"$row")" 2>/dev/null) \
      || { echo "ledger: could not write $to; $low stays open" >&2; return 1; }
    ledger-update '(.next | map(select(.ref == $r))) as $hit
      | .next |= map(select(.ref != $r))
      | .done = ((.done + ($hit | map({ref, text: $t, context, closed_at: $now}))) | .[-20:])
      | .threads |= map(if .question_ref == $r then .question = "" | .question_ref = "" | .question_at = ""
                          | .state = (if .state == "waiting-on-you" then "open" else .state end) else . end)' \
      --arg r "$low" --arg t "$(ledger-text "moved to $to as $newref: $(jq -r .text <<<"$row")")" \
      || { echo "ledger: copied to $to as $newref but could not close $low here" >&2; return 1; }
  elif [[ "$low" =~ ^d[0-9]{1,9}$ ]]; then
    low=$(decisions-id "$low") || return 2
    [[ "$(decisions-status "$low")" == active ]] || { echo "ledger: $low is not an active decision" >&2; return 1; }
    local tdec; tdec="$(dirname "$to")/ccxp-decisions.json"
    if [[ "$tdec" == "$(decisions-file)" || ( -e "$tdec" && "$tdec" -ef "$(decisions-file)" ) ]]; then
      echo "ledger: the target ledger shares this decisions file ($tdec); not moving $low" >&2; return 2
    fi
    row=$(decisions-read | jq -c --arg r "$low" '.decisions[] | select(.ref == $r)')
    local -a dargs=(decision add "$(jq -r .text <<<"$row")" --scope "$(jq -r .scope <<<"$row")")
    [[ "$(jq -r .quote <<<"$row")" == "" ]] || dargs+=(--quote "$(jq -r .quote <<<"$row")")
    [[ "$(jq -r .context <<<"$row")" == "" ]] || dargs+=(--context "$(jq -r .context <<<"$row")")
    [[ "$(jq -r .source <<<"$row")" == "" ]] || dargs+=(--source "$(jq -r .source <<<"$row")")
    [[ "$(jq -r .enforced_by <<<"$row")" == "" ]] || dargs+=(--enforced-by "$(jq -r .enforced_by <<<"$row")")
    newref=$("${tgt[@]}" "${dargs[@]}" 2>/dev/null | tail -1) && [[ "$newref" =~ ^d[0-9]+$ ]] \
      || { echo "ledger: could not write the decision to $to; $low stays active" >&2; return 1; }
    ledger decision retire "$low" "moved to $to as $newref" >/dev/null \
      || { echo "ledger: copied to $to as $newref but could not retire $low here" >&2; return 1; }
  else
    local th; th=$(thread-resolve "$ref") || { echo "ledger: unknown ref or thread: $ref" >&2; return 1; }
    row=$(ledger-read | jq -c --arg s "$th" '.threads[] | select(.slug == $s)')
    local -a targs=(thread add "$th" --title "$(jq -r .title <<<"$row")" --state "$(jq -r .state <<<"$row")")
    [[ "$(jq -r .question <<<"$row")" == "" ]] || targs+=(--question "$(jq -r .question <<<"$row")")
    [[ "$(jq -r .briefing <<<"$row")" == "" ]] || targs+=(--context "$(jq -r .briefing <<<"$row")")
    "${tgt[@]}" "${targs[@]}" >/dev/null 2>&1 \
      || { echo "ledger: could not write thread $th to $to (already there?); it stays open here" >&2; return 1; }
    local k v
    for k in task pr; do
      while IFS= read -r v; do
        [[ -z "$v" ]] || "${tgt[@]}" thread link "$th" "$k" "$v" >/dev/null 2>&1 \
          || echo "ledger: warning: could not copy $k link $v of thread $th" >&2
      done < <(jq -r --arg k "$k" '.links[($k + "s")][]?' <<<"$row")
    done
    newref="$th"
    ledger-update '.threads |= map(if .slug == $s then .state = "closed" | .question = "" | .question_ref = "" | .question_at = ""
        | .title = (.title + " [moved to " + $to + "]") | .updated_at = $now else . end)' --arg s "$th" --arg to "$to" \
      || { echo "ledger: copied to $to but could not close thread $th here" >&2; return 1; }
  fi
  printf '%s -> %s: %s\n' "$ref" "$to" "$newref"
}

# ---- lint-profile: warn about entries whose repo belongs to the other Claude profile (T20261207-874095) ----
# ledger.sh lint-profile: one line per mismatch, "<ref>: scope repo:<name> belongs to profile <dir> (this one: <dir>); repair: ledger.sh move ...".
# Checked: active decisions with `--scope repo:<name>`. Running, Next and Parked rows and threads record no repo, so there is
# nothing to compare for them yet. The repo -> profile mapping is _session/repo-profile.sh (shared resolver); an entry with no
# repo scope, or whose repo does not resolve to a profile, is skipped silently. Warn only: always exits 0.
ledger-lint-profile() {
  local resolver; resolver="$(dirname "${BASH_SOURCE[0]}")/../../_session/repo-profile.sh"
  [[ -r "$resolver" && -n "${CCXP_PROFILE_DIR:-}" ]] || return 0
  local me; me=$(cd -P "$CCXP_PROFILE_DIR" 2>/dev/null && pwd) || me="${CCXP_PROFILE_DIR%/}"
  local ref scope repo owner rown
  while IFS=$'\t' read -r ref scope; do
    repo="${scope#repo:}"
    owner=$(bash "$resolver" "$repo" 2>/dev/null) || continue
    [[ -n "$owner" ]] || continue
    rown=$(cd -P "$owner" 2>/dev/null && pwd) || continue   # a profile dir that does not exist cannot be told apart: skip
    [[ "$rown" != "$me" ]] || continue
    printf '%s: scope repo:%s belongs to profile %s (this one: %s); repair: ledger.sh move %s --to-ledger %s/ccxp-ledger.json\n' \
      "$ref" "$repo" "$rown" "$me" "$ref" "$rown"
  done < <(decisions-read | jq -r '.decisions[] | select(.status == "active" and (.scope | startswith("repo:"))) | [.ref, .scope] | @tsv')
  return 0
}

ledger() {
  local cmd="${1:-show}"; shift || true
  case "$cmd" in
    start)
      ledger-args "$@" || return 2
      ledger-int "${POS[0]:-}" || return 2
      [[ "$HAVE_TASK" == true && "$HAVE_NOTASK" == true ]] && { echo "ledger: --task and --no-task are exclusive" >&2; return 2; }
      local title; title=$(printf '%s' "${POS[1]:-}" | tr -d '\000-\037\177' | cut -c1-120)
      if [[ "$PSTDIN" == true ]]; then
        PF=$(ledger-save-prompt "$((10#${POS[0]}))") || return 2; HAVE_PF=true
      fi
      local SHA=""; [[ "$HAVE_PF" == true && -f "$PF" ]] && SHA=$(ledger-sha "$PF")
      local TH=""
      if [[ "$HAVE_THR" == true ]]; then
        TH=$(thread-resolve "$THR") || { echo "ledger: unknown thread: $THR" >&2; return 2; }
      elif [[ -n "${CCXP_THREAD:-}" ]]; then
        TH=$(thread-resolve "$CCXP_THREAD" 2>/dev/null) || TH=""
      fi
      ledger-log-start "$((10#${POS[0]}))"
      ledger-update '(.running | map(select(.job == $n)) | .[0]) as $old
        | .running = ([.running[] | select(.job != $n)]
                      + [{job: $n, title: $t, context: (if $hc then $c else ($old.context // "") end),
                          prompt: (if $hp then $p else ($old.prompt // "") end),
                          sha: (if $hp then $sha else ($old.sha // "") end),
                          started_on: (if ($old.started_on // "") != "" then $old.started_on else $day end),
                          agent: (if $ha then $a else ($old.agent // "") end),
                          flags: (if $hf then $f else ($old.flags // "") end),
                          task: (if $ht then $tk elif $hn then "" else ($old.task // "") end),
                          no_task: (if $hn then $nt elif $ht then "" else ($old.no_task // "") end),
                          thread: (if $th != "" then $th else ($old.thread // "") end),
                          resumed: ($old.resumed // 0),
                          started_at: (if $hs then $s elif ($old.started_at // "") != "" then $old.started_at else $hm end)}] | sort_by(.job))
        | .lifetime_jobs = ([.lifetime_jobs, $n] | max)
        | (.running[] | select(.job == $n) | .thread) as $jt
        | if $jt != "" and (.threads | map(.slug) | index($jt)) then
            .threads |= map(if .slug == $jt then .links.jobs = ((.links.jobs + [$n]) | unique) else .links.jobs -= [$n] end)
            | .aliases["r" + ($n | tostring)] = $jt
          else . end' \
        --argjson n "$((10#${POS[0]}))" --arg t "$title" --arg c "$CTX" --argjson hc "$HAVE_CTX" --arg hm "$(date +%H:%M)" --arg s "$SAT" --argjson hs "$HAVE_SAT" --arg day "$(date +%F)" --arg sha "$SHA" \
        --arg p "$PF" --argjson hp "$HAVE_PF" --arg a "$AGT" --argjson ha "$HAVE_AGT" --arg f "$FLG" --argjson hf "$HAVE_FLG" \
        --arg tk "$TASK" --argjson ht "$HAVE_TASK" --arg nt "$NOTASK" --argjson hn "$HAVE_NOTASK" --arg th "$TH" ;;
    finish)
      ledger-int "${1:-}" || return 2
      local pf warn; pf="$(ledger-prompt-dir)/$((10#$1)).md"
      warn=$(ledger-read | jq -r --argjson n "$((10#$1))" "$LEDGER_JQ_TASK"'.running[] | select(.job == $n and untasked) | "r\(.job)"' 2>/dev/null) || warn=""
      ledger-update '.running |= map(select(.job != $n))' --argjson n "$((10#$1))" || return 1
      [[ -f "$pf" ]] && unlink "$pf" 2>/dev/null
      [[ -z "$warn" ]] || echo "ledger: warning: $warn is a repo-changing job that ended without a task id; file one with /new-task and drive it, or pass --no-task \"<reason>\" (see agent-pairing/task-per-job.md)" >&2
      return 0 ;;
    stats) ledger-stats "$@" ;;
    reconcile)
      local alive="" have=false
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --alive) [[ $# -ge 2 ]] || { echo "ledger: --alive needs a list (or -)" >&2; return 2; }
            alive="$2"; have=true; shift 2 ;;
          *) echo "usage: ledger.sh reconcile --alive <n,n,...|->" >&2; return 2 ;;
        esac
      done
      [[ "$have" == true ]] || { echo "usage: ledger.sh reconcile --alive <n,n,...|->  (the alive list is required, may be empty)" >&2; return 2; }
      [[ "$alive" == "-" ]] && alive=$(cat)
      alive=$(printf '%s' "$alive" | tr ',\n\t' '   ')
      local a ids=""
      for a in $alive; do
        a="${a#[#r]}"
        [[ "$a" =~ ^[0-9]{1,9}$ ]] || { echo "ledger: bad alive job number: $a" >&2; return 2; }
        ids+="$((10#$a)),"
      done
      local job title ctx prompt started agent flags resumed sha on check
      while IFS=$'\t' read -r job title ctx prompt started agent flags resumed sha on; do
        [[ -n "$job" ]] || continue
        check="-"
        [[ "$prompt" != "-" && ! -f "$prompt" ]] && prompt="-"
        if [[ "$prompt" != "-" ]]; then
          if [[ "$sha" == "-" ]]; then check="unknown"
          elif [[ "$(ledger-sha "$prompt")" == "$sha" ]]; then check="ok"; else check="changed"; fi
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$job" "$title" "$ctx" "$prompt" "$started" "$agent" "$flags" "$resumed" "$check" "$on"
      done < <(ledger-read | jq -r --argjson alive "[${ids%,}]" '
        .running[] | select(.job as $j | ($alive | index($j)) == null)
        | [.job, .title, .context, .prompt, .started_at, .agent, .flags, .resumed, .sha, .started_on]
        | map(if . == "" then "-" else tostring end) | join("\t")') ;;
    set-started)
      ledger-int "${1:-}" || return 2
      ledger-hm "${2:-}" || return 2
      ledger-update 'if (.running | map(.job) | index($n)) then .running |= map(if .job == $n then .started_at = $s else . end)
                     else error("no such running job") end' --argjson n "$((10#$1))" --arg s "$2" \
        || { echo "ledger: no running job r$1" >&2; return 1; } ;;
    resumed)
      ledger-int "${1:-}" || return 2
      ledger-update 'if (.running | map(.job) | index($n)) then .running |= map(if .job == $n then .resumed += 1 else . end)
                     else error("no such running job") end' --argjson n "$((10#$1))" \
        || { echo "ledger: no running job r$1" >&2; return 1; } ;;
    park)
      ledger-args "$@" || return 2
      local k extra; k=$(ledger-kid "${POS[0]:-}") || return 2
      extra=$(jq -nc --arg c "$CTX" --arg t "$TTL" --argjson hc "$HAVE_CTX" --argjson ht "$HAVE_TTL" \
        '(if $hc then {context: $c} else {} end) + (if $ht and $t != "" then {title: $t} else {} end)')
      ledger-update '(if (.parked | map(.id) | index($k)) then .parked |= map(if .id == $k then . + $x else . end)
                      else .parked += [{id: $k, context: ""} + $x] end)
        | .ref_counters.k = ([.ref_counters.k, ($k[1:] | tonumber)] | max)' --arg k "$k" --argjson x "$extra" || return 1
      [[ "$(jq -r --arg k "$k" '.parked[] | select(.id == $k) | .context' <<<"$LEDGER_LAST")" != "" ]] \
        || echo "ledger: warning: $k has no context (pass --context <abs path>)" >&2 ;;
    unpark)
      local k; k=$(ledger-kid "${1:-}") || return 2
      ledger-update '.parked |= map(select(.id != $k))' --arg k "$k" ;;
    set-parked)
      ledger-int "${1:-}" || return 2
      echo "ledger: set-parked is deprecated and does nothing (the parked count is the length of the parked array)" >&2 ;;
    set-counter)
      if [[ "${1:-}" == d ]]; then
        ledger-int "${2:-}" || return 2
        [[ ${#2} -le 8 ]] || { echo "ledger: decision counter must be at most 8 digits" >&2; return 2; }
        decisions-update '.counter = ([.counter, $v] | max)' --argjson v "$((10#$2))"; return
      fi
      [[ "${1:-}" =~ ^[nsk]$ ]] || { echo "ledger: set-counter prefix must be n, s, k or d: ${1:-}" >&2; return 2; }
      ledger-int "${2:-}" || return 2
      ledger-update '.ref_counters[$p] = $v' --arg p "$1" --argjson v "$((10#$2))" ;;
    render) ledger-render-text ;;
    reply)
      local tldr="" nodec=yes
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --tldr) [[ $# -ge 2 ]] || { echo "ledger: --tldr needs text" >&2; return 2; }
            tldr=$(ledger-clip "$2" 300); shift 2 ;;
          --no-decisions) nodec=no; shift ;;
          *) echo "usage: ledger.sh reply [--tldr <text>] [--no-decisions]" >&2; return 2 ;;
        esac
      done
      ledger-reply "$tldr" "$([[ "$nodec" == no ]] && echo no || echo yes)" ;;
    thread) ledger-thread "$@" ;;
    decision) ledger-decision "$@" ;;
    move) ledger-move "$@" ;;
    lint-profile) ledger-lint-profile ;;
    context) case "${1:-}" in
        set) shift; ledger-context-set "$@" ;;
        *) echo "usage: ledger.sh context set <d<n>|n<k>|r<n>|k<n>> <abs path>" >&2; return 2 ;;
      esac ;;
    authz) ledger-authz "$@" ;;
    ctxname) [[ -n "${1:-}" ]] || { echo "usage: ledger.sh ctxname <file name>" >&2; return 2; }
      ledger-ctxname "$1" ;;
    check) ledger-check "${1:-}" ;;
    next | input | action) case "${1:-}" in
        add) shift; ledger-args "$@" || return 2
          [[ -n "$CTX" ]] || echo "ledger: warning: next add without --context (every item needs a context file)" >&2
          if [[ "$HAVE_THR" == true ]]; then thread-resolve "$THR" >/dev/null || { echo "ledger: unknown thread: $THR (nothing added)" >&2; return 2; }; fi
          local added; added=$(ledger-add "${POS[0]:-}" "$CTX" "$REF") || return $?
          printf '%s\n' "$added"
          if [[ "$HAVE_THR" == true ]]; then thread-adopt-next "$THR" "$added" || return $?; fi
          # soft naming check: a Next item's context file is n<k>-r<job>-t<taskid>-<slug>.md; every legacy form also passes
          # (prefix test only; reserve the ref first: ref next n, then --ref)
          [[ -z "$CTX" || "${CTX##*/}" == "$added"-* ]] \
            || echo "ledger: warning: context file ${CTX##*/} should start with $added- (n<k>-r<job>-t<taskid>-<slug>.md, parts left out when absent; legacy n<k>-j<job>-<slug>[-t<taskid>].md and n<k>-<slug>[-T<taskid>].md also accepted; reserve the ref with 'ref next n', then pass --ref)" >&2 ;;
        done) ledger-done "${2:-}" ;;
        set) shift; ledger-args "$@" || return 2; ledger-set "${POS[0]:-}" ;;
        *) echo "usage: ledger.sh next add <text> [--context <path>] [--ref nN] | next done <ref> | next set <ref> [--text t] [--context p]  (input/action: deprecated aliases)" >&2; return 2 ;;
      esac ;;
    ref) case "${1:-}" in
        next)
          if [[ "${2:-}" == d ]]; then
            decisions-update '.counter += 1' || return 1
            jq -r '"d" + (.counter | tostring)' <<<"$DECISIONS_LAST"; return
          fi
          [[ "${2:-}" =~ ^[nsk]$ ]] || { echo "ledger: ref next prefix must be n, s, k or d: ${2:-}" >&2; return 2; }
          ledger-update '.ref_counters[$p] += 1' --arg p "$2" || return 1
          jq -r --arg p "$2" '$p + (.ref_counters[$p] | tostring)' <<<"$LEDGER_LAST" ;;
        bump)
          local r p n; r=$(printf '%s' "${2:-}" | tr 'NSKD' 'nskd'); p="${r:0:1}"
          if [[ "$p" == d ]]; then
            n=$(decisions-id "$r") || return 2
            [[ ${#n} -le 9 ]] || { echo "ledger: decision counter must be at most 8 digits" >&2; return 2; }
            decisions-update '.counter = ([.counter, $n] | max)' --argjson n "${n#d}"; return
          fi
          ledger-prefix "$p" || return 2
          n=$(ledger-refnum "$r") || return 2
          ledger-update '.ref_counters[$p] = ([.ref_counters[$p], $n] | max)' --arg p "$p" --argjson n "$n" ;;
        *) echo "usage: ledger.sh ref next <n|s|k|d> | ref bump <ref>" >&2; return 2 ;;
      esac ;;
    show)
      if [[ "${1:-}" == "--brief" ]]; then
        ledger-read | jq -r '"running=\(.running | length) parked=\(.parked | length) next=\(.next | length)"' \
          | { read -r line; [[ -f "$(decisions-file)" ]] && line+=" decisions=$(decisions-read | jq '[.decisions[] | select(.status == "active")] | length')"; printf '%s\n' "$line"; }
      elif jq -e 'type == "object"' "$(ledger-file)" >/dev/null 2>&1; then
        local dsum=null
        [[ -f "$(decisions-file)" ]] && dsum=$(decisions-read | jq -c '[.decisions[] | select(.status == "active")] as $a
          | {active: ($a | length), latest: ($a | max_by(.ref[1:] | tonumber) | if . then {ref, text} else null end)}')
        ledger-read | jq -c --argjson d "$dsum" '. + {next_job: (.lifetime_jobs + 1)} + (if $d then {decisions: $d} else {} end)'
      else
        printf '{}\n'
      fi ;;
    *) echo "usage: ledger.sh start <n> <title> [--thread t] | finish <n> | thread add|set|ask|answer|state|link|alias|merge|resolve|default|list|show|migrate | stats [--json] | reconcile --alive <list> | resumed <n> | set-started <n> HH:MM | park <k> | unpark <k> | next add|done|set | set-counter <n|s|k|d> <v> | ref next|bump | decision add|supersede|enforce|retire|list|show | context set <id> <abs path> | move <ref> --to-ledger <path> | lint-profile | authz list|show|set | render | reply [--tldr t] | check <file|-> | show [--brief]" >&2; return 2 ;;
  esac
}

if [[ "${BASH_SOURCE[0]:-}" == "${0:-}" ]]; then
  ledger "$@"
fi
