#!/usr/bin/env bash
# line-counter.sh: the owner-facing reply line numbers of the ccxp-agent persona (agent-pairing/line-numbers.md).
#   reserve <n>   print n ready prefixes, one per line (`  7`, `  8`, ...), advancing the one running counter
#   number        filter: read text on stdin, give every non-blank line its own prefix (see below)
#   peek          print the next number (read-only)
# One counter per profile, stored beside the ledger (CCXP_LEDGER_FILE or $CLAUDE_CONFIG_DIR/ccxp-ledger.json) as
# `ccxp-line-counter`, mode 600. Numbers run 1..999 and wrap 999 -> 1; a citation means the most recent line with
# that number, resolved from the conversation (a restart that loses it falls back to threads, threads.md).
# Format: inline code, right-aligned in 3 characters, e.g. `  7` and `105`.
# `number` flattens markdown so nothing renders without a number: bullet and ordered-list markers and indentation are
# dropped (one numbered line per item), table separator rows are dropped (each row is numbered), code fence lines are
# dropped (each code line is numbered), blank lines stay blank and unnumbered.
set -euo pipefail

[ -r "$(dirname "${BASH_SOURCE[0]}")/../../_session/profile-dir.sh" ] && . "$(dirname "${BASH_SOURCE[0]}")/../../_session/profile-dir.sh"

function lc-file() {
  local l="${CCXP_LEDGER_FILE:-${CCXP_PROFILE_DIR:-.}/ccxp-ledger.json}"
  printf '%s/ccxp-line-counter' "$(dirname "$l")"
}

function lc-prefix() { printf '`%3d`' "$1"; }

# Print the first number of a block of $1 numbers and advance the counter (serialized by a lock directory).
function lc-take() {
  local n="$1" f lock cur i=0
  f="$(lc-file)"; lock="$f.lock"; mkdir -p "$(dirname "$f")"
  while ! mkdir "$lock" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 50 ]; then
      if [ -n "$(find "$lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then rmdir "$lock" 2>/dev/null || true; i=0; continue; fi
      echo "line-counter: lock busy" >&2; return 1
    fi
    sleep 0.1
  done
  cur="$(cat "$f" 2>/dev/null || true)"
  [[ "$cur" =~ ^[0-9]{1,3}$ ]] && ((10#$cur >= 1 && 10#$cur <= 999)) || cur=1
  cur=$((10#$cur))
  ( umask 077; printf '%d\n' $(( (cur - 1 + n) % 999 + 1 )) > "$f.tmp.$$" && mv "$f.tmp.$$" "$f" ) || { rmdir "$lock"; return 1; }
  rmdir "$lock"
  printf '%d' "$cur"
}

function lc-reserve() {
  local n="${1:-}" start k num
  [[ "$n" =~ ^[0-9]{1,3}$ ]] && ((10#$n >= 1 && 10#$n <= 400)) || { echo "usage: line-counter.sh reserve <1-400>" >&2; return 2; }
  n=$((10#$n))
  start="$(lc-take "$n")"
  for ((k = 0; k < n; k++)); do num=$(( (start - 1 + k) % 999 + 1 )); lc-prefix "$num"; printf '\n'; done
}

function lc-number() {
  local lines=() line body in_fence=0
  while IFS= read -r line || [ -n "$line" ]; do lines+=("$line"); done
  local out=() n=0
  for line in ${lines[@]+"${lines[@]}"}; do
    line="${line%$'\r'}"
    if [[ "$line" =~ ^[[:space:]]*(\`\`\`|~~~) ]]; then in_fence=$((1 - in_fence)); continue; fi
    if [ "$in_fence" -eq 0 ] && [[ "$line" =~ ^[[:space:]]*\|?[[:space:]]*:?-{3,}:?[[:space:]]*(\|[[:space:]]*:?-{3,}:?[[:space:]]*)+\|?[[:space:]]*$ ]]; then continue; fi
    body="$line"
    if [ "$in_fence" -eq 0 ]; then
      body="${body#"${body%%[![:space:]]*}"}"
      if [[ "$body" =~ ^([-*+]|[0-9]+[.\)])[[:space:]]+(.*)$ ]]; then body="${BASH_REMATCH[2]}"; fi
    fi
    out+=("$body")
    [[ -n "${body//[[:space:]]/}" ]] && n=$((n + 1))
  done
  [ "$n" -gt 0 ] || { printf '%s\n' "${out[@]+"${out[@]}"}"; return 0; }
  local start k=0 num body2
  start="$(lc-take "$n")"
  for body2 in "${out[@]}"; do
    if [[ -z "${body2//[[:space:]]/}" ]]; then printf '\n'; continue; fi
    num=$(( (start - 1 + k) % 999 + 1 )); k=$((k + 1))
    printf '%s %s\n' "$(lc-prefix "$num")" "$body2"
  done
}

function line-counter() {
  case "${1:-}" in
    reserve) shift; lc-reserve "$@" ;;
    number) lc-number ;;
    peek) local c; c="$(cat "$(lc-file)" 2>/dev/null || true)"; [[ "$c" =~ ^[0-9]{1,3}$ ]] || c=1; echo "$((10#$c))" ;;
    *) echo "usage: line-counter.sh reserve <n> | number | peek" >&2; return 2 ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then line-counter "$@"; fi
