#!/usr/bin/env bats
# Tests for agent-pairing/scripts/line-counter.sh: owner-facing reply line numbers.

load test_helper
LC="$REPO_ROOT/agent-pairing/scripts/line-counter.sh"

setup() {
  export CCXP_LEDGER_FILE="$BATS_TEST_TMPDIR/ccxp-ledger.json"
}

@test "reserve prints right-aligned inline-code prefixes and advances one running counter" {
  run bash "$LC" reserve 3
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '`  1`\n`  2`\n`  3`')" ]
  run bash "$LC" reserve 2
  [ "$output" = "$(printf '`  4`\n`  5`')" ]
  [ "$(bash "$LC" peek)" = 6 ]
  [ "$(ls -l "$BATS_TEST_TMPDIR/ccxp-line-counter" | cut -c1-10)" = "-rw-------" ]
}

@test "the counter wraps 999 to 1 and a three-digit number is not padded" {
  echo 998 > "$BATS_TEST_TMPDIR/ccxp-line-counter"
  run bash "$LC" reserve 4
  [ "$output" = "$(printf '`998`\n`999`\n`  1`\n`  2`')" ]
  [ "$(bash "$LC" peek)" = 3 ]
}

@test "number: every non-blank line gets its own number, bullets are flattened, blank lines stay blank" {
  run bash -c 'printf "Intro line\n\n- first\n  - nested\n* second\n1. third\n" | bash "$1" number' _ "$LC"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '`  1` Intro line\n\n`  2` first\n`  3` nested\n`  4` second\n`  5` third')" ]
}

@test "number: table rows are numbered and the separator row is dropped; fences dropped, code lines numbered" {
  run bash -c 'printf "| a | b |\n|---|---|\n| 1 | 2 |\n\`\`\`\nrm x\nls\n\`\`\`\n" | bash "$1" number' _ "$LC"
  [ "$output" = "$(printf '`  1` | a | b |\n`  2` | 1 | 2 |\n`  3` rm x\n`  4` ls')" ]
}

@test "number: a file:// line keeps the URL intact after the prefix, numbering continues across calls" {
  bash "$LC" reserve 5 >/dev/null
  run bash -c 'printf "file:///tmp/x.md\nLedger: /tmp/l.md\n" | bash "$1" number' _ "$LC"
  [ "$output" = "$(printf '`  6` file:///tmp/x.md\n`  7` Ledger: /tmp/l.md')" ]
}

@test "a damaged counter file restarts at 1; bad usage exits 2" {
  echo garbage > "$BATS_TEST_TMPDIR/ccxp-line-counter"
  [ "$(bash "$LC" peek)" = 1 ]
  run bash "$LC" reserve 0
  [ "$status" -eq 2 ]
  run bash "$LC" bogus
  [ "$status" -eq 2 ]
}

@test "empty input prints nothing and does not move the counter" {
  run bash -c 'printf "" | bash "$1" number' _ "$LC"
  [ "$status" -eq 0 ]
  [ "$(bash "$LC" peek)" = 1 ]
}

@test "number: empty stdin works, a bare --- rule is kept, CRLF is stripped" {
  run bash -c ': | bash "$1" number' _ "$LC"
  [ "$status" -eq 0 ]
  run bash -c 'printf -- "---\n* x\r\n" | bash "$1" number' _ "$LC"
  [ "$output" = "$(printf '`  1` ---\n`  2` x')" ]
}
