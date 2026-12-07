#!/usr/bin/env bash
# merge.sh <pr-number> [--auto] — the only way /address-pr merges: runs the hard
# gate (pre-merge-check.sh) and merges ONLY when it exits 0. A non-zero gate
# stops here with exit 30 and no `gh pr merge` is attempted. Never chain a bare
# `gh pr merge` after the gate with `;` or `||`: a repo without branch protection
# (ccxp-skills main) enforces nothing on GitHub's side, so this is the enforcement.
#
#   --auto   arm auto-merge (`gh pr merge --auto`); without it, merge now.
# Exit: 0 merge (or auto-merge arming) succeeded | 30 gate failed, NOT merged |
#       2 usage | other = gh pr merge's own exit code.
# Gates run, in order: pre-merge-check.sh, then _support/gate-pr.sh (no-op for non-support PRs).
# Env (tests): PRE_MERGE_CHECK_SH, SUPPORT_GATE_SH, GH_SH override the sibling scripts.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRE_MERGE_CHECK_SH="${PRE_MERGE_CHECK_SH:-$HERE/pre-merge-check.sh}"
SUPPORT_GATE_SH="${SUPPORT_GATE_SH:-$HERE/../../_support/gate-pr.sh}"
GH_SH="${GH_SH:-$HERE/../../_gh/gh.sh}"

pr="${1:-}"; mode="${2:-}"
if ! [[ "$pr" =~ ^[0-9]+$ ]] || { [ -n "$mode" ] && [ "$mode" != "--auto" ]; } || [ "$#" -gt 2 ]; then
  echo "usage: merge.sh <pr-number> [--auto]" >&2; exit 2
fi

if ! bash "$PRE_MERGE_CHECK_SH" "$pr"; then
  echo "merge.sh: pre-merge-check.sh failed for PR #$pr: NOT merging. Fix the failures and re-run the gate." >&2
  exit 30
fi
if ! bash "$SUPPORT_GATE_SH" "$pr"; then
  echo "merge.sh: support gate (_support/gate-pr.sh) blocked PR #$pr: NOT merging." >&2
  exit 30
fi

args=(pr merge "$pr")
[ "$mode" = "--auto" ] && args+=(--auto)
args+=(--rebase --delete-branch)
bash "$GH_SH" "${args[@]}"
