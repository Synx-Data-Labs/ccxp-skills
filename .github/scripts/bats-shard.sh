#!/usr/bin/env bash
# .github/scripts/bats-shard.sh — print the bats files one CI shard runs (T20261207-272360).
#
# Usage: bats-shard.sh <index> <count> [file...]
#   index  0-based shard number, 0 <= index < count
#   count  number of shards
#   file   defaults to the suite: tests/*.bats _docs/*.bats _slack/*.bats (run from the repo root)
#
# Deterministic: files are ordered by @test count (desc) then name, and each goes to
# the currently lightest shard (ties: lowest index). Same tree, same split; every
# file lands in exactly one shard.
set -euo pipefail

function shard-files() {
  local index="${1:?index}" count="${2:?count}"
  shift 2
  [[ "$index" =~ ^[0-9]+$ && "$count" =~ ^[1-9][0-9]*$ && "$index" -lt "$count" ]] \
    || { echo "bats-shard: need 0 <= index < count (got $index/$count)" >&2; return 2; }
  local files=("$@") f
  if [[ ${#files[@]} -eq 0 ]]; then
    shopt -s nullglob
    files=(tests/*.bats _docs/*.bats _slack/*.bats)
  fi
  for f in "${files[@]}"; do
    printf '%s\t%s\n' "$(grep -c '^@test' "$f" || true)" "$f"
  done | LC_ALL=C sort -t$'\t' -k1,1nr -k2,2 \
    | awk -F'\t' -v n="$count" -v want="$index" '
        { best = 0; for (i = 1; i < n; i++) if (load[i] < load[best]) best = i
          load[best] += $1 + 1   # +1: per-file setup cost
          if (best == want) print $2 }' \
    | LC_ALL=C sort
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  shard-files "$@"
fi
