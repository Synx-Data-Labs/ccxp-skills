#!/usr/bin/env bash
# wait-pr.sh <pr-number> — settle a PR: poll it (bounded), then RE-READ it and report one outcome.
# The wait never ends in silence: every call returns a distinct exit the caller acts on in the
# same turn. Read-only: it never merges, rebases, closes or edits anything.
#
# stdout (one line) and exit, checked in this order on each poll:
#    0  merged             PR is MERGED: continue to /address-pr §3.4
#   12  closed             CLOSED without merging: stop and report
#   14  conflict           mergeStateStatus DIRTY: rebase (rebase-pr.sh), push, wait again
#   13  checks-failed      a check failed/cancelled/timed out: fix (§2.c), push, wait again
#   10  green-not-merged   checks green and the PR is mergeable: run merge.sh now
#   15  blocked-approval   checks green but approval is missing (REVIEW_REQUIRED, CHANGES_REQUESTED, BLOCKED)
#   16  behind             head is BEHIND the base branch: rebase, push, wait again
#   11  still-pending      checks still running when TRIES ran out: call again (bounded by deadline)
#   17  budget-exhausted   WAIT_PR_DEADLINE passed while still pending: stop with NEEDS INPUT/STUCK
#    4  unreadable         gh failed (or returned unusable JSON) on every poll; never read as green
#    2  usage
# Pending states (checks queued/running, mergeStateStatus UNKNOWN) keep polling; everything else
# returns at once.
#
# Env: WAIT_PR_TRIES (default 15, >=1), WAIT_PR_INTERVAL seconds (default 10, >=0),
#      WAIT_PR_DEADLINE epoch seconds (optional total budget across repeated calls).
# Env (tests): GH_SH overrides the gh wrapper (default _gh/gh.sh); WAIT_PR_NOW overrides `date +%s`.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GH_SH="${GH_SH:-$HERE/../../_gh/gh.sh}"
TRIES="${WAIT_PR_TRIES:-15}"
INTERVAL="${WAIT_PR_INTERVAL:-10}"
DEADLINE="${WAIT_PR_DEADLINE:-}"

usage() { echo "usage: wait-pr.sh <pr-number>" >&2; exit 2; }
[ "$#" -eq 1 ] || usage
pr="$1"
[[ "$pr" =~ ^[0-9]+$ ]] || usage
[[ "$TRIES" =~ ^[0-9]+$ ]] && [ "$TRIES" -ge 1 ] || { echo "wait-pr.sh: WAIT_PR_TRIES must be an integer >= 1" >&2; exit 2; }
[[ "$INTERVAL" =~ ^[0-9]+$ ]] || { echo "wait-pr.sh: WAIT_PR_INTERVAL must be an integer >= 0" >&2; exit 2; }
[ -z "$DEADLINE" ] || [[ "$DEADLINE" =~ ^[0-9]+$ ]] || { echo "wait-pr.sh: WAIT_PR_DEADLINE must be epoch seconds" >&2; exit 2; }

# One jq pass: PR JSON -> one word (merged|closed|conflict|failed|pending|green|behind|approval|unknown).
CLASSIFY='
  def bad:  ["FAILURE","TIMED_OUT","CANCELLED","ACTION_REQUIRED","STARTUP_FAILURE","STALE"];
  def badstate: ["FAILURE","ERROR"];
  def waiting: ["PENDING","EXPECTED"];
  (.statusCheckRollup // []) as $r
  | ($r | any(.[]; ((.conclusion // "") as $c | bad | index($c)) != null
                   or ((.state // "") as $s | badstate | index($s)) != null)) as $failed
  | ($r | any(.[]; ((.status // "COMPLETED") != "COMPLETED")
                   or ((.state // "") as $s | waiting | index($s)) != null)) as $pending
  | (.mergeStateStatus // "UNKNOWN") as $m
  | if   .state == "MERGED" then "merged"
    elif .state == "CLOSED" then "closed"
    elif .state != "OPEN"   then "unknown"
    elif $m == "DIRTY"      then "conflict"
    elif $failed            then "failed"
    elif $pending or $m == "UNKNOWN" then "pending"
    elif $m == "BEHIND"     then "behind"
    elif $m == "BLOCKED" or (.reviewDecision // "") == "REVIEW_REQUIRED" or (.reviewDecision // "") == "CHANGES_REQUESTED" then "approval"
    else "green" end'

now() { if [ -n "${WAIT_PR_NOW:-}" ]; then echo "$WAIT_PR_NOW"; else date +%s; fi; }

read_ok=0 i=1
while [ "$i" -le "$TRIES" ]; do
  out="$(bash "$GH_SH" pr view "$pr" --json state,mergeStateStatus,reviewDecision,statusCheckRollup 2>/dev/null | jq -r "$CLASSIFY" 2>/dev/null)" || out=""
  case "$out" in
    merged)   echo "merged"; exit 0 ;;
    closed)   echo "closed"; exit 12 ;;
    conflict) echo "conflict"; exit 14 ;;
    failed)   echo "checks-failed"; exit 13 ;;
    green)    echo "green-not-merged"; exit 10 ;;
    approval) echo "blocked-approval"; exit 15 ;;
    behind)   echo "behind"; exit 16 ;;
    pending)  read_ok=1 ;;
  esac
  if [ -n "$DEADLINE" ] && [ "$(now)" -ge "$DEADLINE" ] && [ "$read_ok" = 1 ]; then
    echo "budget-exhausted"; exit 17
  fi
  [ "$i" -lt "$TRIES" ] && sleep "$INTERVAL"
  i=$((i + 1))
done
if [ "$read_ok" = 1 ]; then echo "still-pending"; exit 11; fi
echo "wait-pr.sh: could not read the state of PR #$pr" >&2
exit 4
