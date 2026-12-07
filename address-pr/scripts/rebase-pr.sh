#!/usr/bin/env bash
# rebase-pr.sh [base-branch] — rebase the checked-out PR branch onto origin/<base> (default main).
# For a DIRTY PR (wait-pr.sh exit 14). Conflicts confined to the queue bookkeeping file
# (dev/TODO/queue.md) are resolved mechanically: keep both sides, drop duplicate task lines.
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

# Keep both sides of every conflict region and drop repeated task lines ("- [T..." entries),
# preserving first occurrence order. Non-task lines are never deduplicated.
resolve-queue() {
  local f="$1" tmp
  tmp="$(mktemp)" || return 1
  grep -v -e '^<<<<<<< ' -e '^=======$' -e '^>>>>>>> ' "$f" \
    | awk '/^- \[T[0-9]/ { if (seen[$0]++) next } { print }' > "$tmp" && cat "$tmp" > "$f"
  local rc=$?
  rm -f "$tmp"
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
      resolve-queue "$f" && git add "$f" || { git rebase --abort >/dev/null 2>&1; return 3; }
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
