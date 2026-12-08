#!/usr/bin/env bats
# .github/scripts/bats-shard.sh splits the suite across CI shards (T20261207-272360).

load test_helper

SHARD="$REPO_ROOT/.github/scripts/bats-shard.sh"

function setup() { cd "$REPO_ROOT"; }

@test "the 4 shards partition the suite: every file exactly once" {
  all=$(ls tests/*.bats _docs/*.bats _slack/*.bats | LC_ALL=C sort)
  got=$(for i in 0 1 2 3; do bash "$SHARD" "$i" 4; done | LC_ALL=C sort)
  [ "$got" = "$all" ]
  [ -z "$(printf '%s\n' "$got" | uniq -d)" ]
}

@test "the split is deterministic" {
  [ "$(bash "$SHARD" 2 4)" = "$(bash "$SHARD" 2 4)" ]
}

@test "shards are balanced by @test count (within 5 percent)" {
  min=999999 max=0
  for i in 0 1 2 3; do
    n=$(bash "$SHARD" "$i" 4 | xargs grep -c '^@test' | awk -F: '{s+=$2} END {print s}')
    (( n < min )) && min=$n
    (( n > max )) && max=$n
  done
  (( (max - min) * 100 <= max * 5 ))
}

@test "explicit file list is split, not the default suite" {
  run bash "$SHARD" 0 2 tests/bats_shard.bats tests/mode.bats
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
}

@test "index out of range is rejected" {
  run bash "$SHARD" 4 4
  [ "$status" -eq 2 ]
  run bash "$SHARD" 0 0
  [ "$status" -eq 2 ]
}
