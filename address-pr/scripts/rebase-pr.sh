#!/usr/bin/env bash
# rebase-pr.sh [base-branch] — rebase the checked-out PR branch onto origin/<base> (default main).
# For a DIRTY PR (wait-pr.sh exit 14). Conflicts confined to the queue bookkeeping file
# (dev/TODO/queue.md) are resolved mechanically by a line-level 3-way merge (see resolve-queue).
# Any other conflicted file aborts the rebase and exits 20 (caller: NEEDS INPUT with the file list).
# It never pushes: after exit 0 run `fresh-base.sh check` / tests, then `git push --force-with-lease`.
#
# stdout (one line) and exit:
#   0  up-to-date | rebased | rebased-queue (queue.md conflict resolved mechanically)
#  20  conflict-other: <files> (rebase aborted, tree restored)
#   3  git failed / dirty tree / on the base branch
#   2  usage

set -uo pipefail

BOOKKEEPING="dev/TODO/queue.md"

# 3-way merge of the queue by lines, using the index stages of the conflicted file
# (1 = base, 2 = origin/<base> side, 3 = this PR's commit): start from origin's queue, drop
# lines the PR deleted (in base, not in the PR), append lines the PR added (in the PR, not in
# base, not already in origin). A task the PR closed therefore stays closed.
resolve-queue() {
  local f="$1" d rc
  d="$(mktemp -d)" || return 1
  git show ":1:$f" > "$d/base" 2>/dev/null || : > "$d/base"
  if ! git show ":2:$f" > "$d/ours" 2>/dev/null || ! git show ":3:$f" > "$d/theirs" 2>/dev/null; then
    rm -rf "$d"; return 1
  fi
  awk '
    w == 1 { base[$0] = 1; next }
    w == 2 { theirs[$0] = 1; next }
    w == 3 { ours[$0] = 1; if ($0 != "" && ($0 in base) && !($0 in theirs)) next; print; next }
    { if ($0 != "" && !($0 in base) && !($0 in ours)) print }
  ' w=1 "$d/base" w=2 "$d/theirs" w=3 "$d/ours" w=4 "$d/theirs" > "$d/out"
  rc=$?
  [ "$rc" -eq 0 ] && cat "$d/out" > "$f"
  rm -rf "$d"
  return $rc
}

rebase-pr() {
  local base="${1:-main}" branch conflicted other f rc
  branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)" || { echo "rebase-pr.sh: not a git repo" >&2; return 3; }
  [ "$branch" != "$base" ] && [ "$branch" != HEAD ] || { echo "rebase-pr.sh: refusing to rebase '$branch'" >&2; return 3; }
  [ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "rebase-pr.sh: working tree not clean" >&2; return 3; }
  git fetch -q origin "$base" || { echo "rebase-pr.sh: fetch failed" >&2; return 3; }

  if git merge-base --is-ancestor "origin/$base" HEAD; then echo "up-to-date"; return 0; fi
  if git rebase "origin/$base" >/dev/null 2>&1; then echo "rebased"; return 0; fi

  rebase-in-progress || { echo "rebase-pr.sh: rebase failed without a conflict" >&2; return 3; }
  local used_queue=0
  while rebase-in-progress; do
    conflicted="$(git diff --name-only --diff-filter=U)"
    other="$(printf '%s\n' "$conflicted" | grep -v -x -e "$BOOKKEEPING" -e '' || true)"
    if [ -n "$other" ] || [ -z "$conflicted" ]; then
      git rebase --abort >/dev/null 2>&1
      if [ -n "$other" ]; then
        echo "conflict-other: $(printf '%s' "$other" | tr '\n' ' ' | sed 's/ $//')"; return 20
      fi
      echo "rebase-pr.sh: rebase stopped without a resolvable conflict" >&2; return 3
    fi
    for f in $conflicted; do
      if ! resolve-queue "$f" || ! git add "$f"; then git rebase --abort >/dev/null 2>&1; return 3; fi
    done
    used_queue=1
    GIT_EDITOR=true git rebase --continue >/dev/null 2>&1 || true
  done
  [ "$used_queue" = 1 ] && echo "rebased-queue"
  return 0
}

rebase-in-progress() {
  [ -d "$(git rev-parse --git-path rebase-merge)" ] || [ -d "$(git rev-parse --git-path rebase-apply)" ]
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  [ "$#" -le 1 ] || { echo "usage: rebase-pr.sh [base-branch]" >&2; exit 2; }
  rebase-pr "$@"
fi
