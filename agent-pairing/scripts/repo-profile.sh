#!/usr/bin/env bash
# repo-profile.sh <repo path>: which Claude profile does the repo resolve to, compared with this session's?
# Read-only, no network. Prints one line `<same|other|unknown> <repo profile dir or ->` and exits 0
# (exit 2 = usage). Resolution, first hit wins:
#   1. the nearest `.envrc` at or above the repo that sets CLAUDE_CONFIG_DIR (plain or `export`,
#      $HOME / ${HOME} / ~ expanded; `source_up` chains are covered by walking up)
#   2. `direnv exec <repo> printenv CLAUDE_CONFIG_DIR` when direnv exists and the repo is allowed
# The session's own profile is $CLAUDE_CONFIG_DIR, else ~/.claude. Trailing slashes are ignored.
set -euo pipefail

function rp-expand() {
  local v="${1:-}"
  v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
  v="${v//\$\{HOME\}/$HOME}"; v="${v//\$HOME/$HOME}"
  # shellcheck disable=SC2088 # literal tilde match on purpose
  [[ "$v" == "~" || "$v" == "~/"* ]] && v="$HOME${v#\~}"
  while [[ "$v" == */ && "$v" != "/" ]]; do v="${v%/}"; done
  printf '%s' "$v"
}

function rp-from-envrc() {
  local d="$1" line val
  while :; do
    if [ -r "$d/.envrc" ]; then
      line="$(grep -E '^[[:space:]]*(export[[:space:]]+)?CLAUDE_CONFIG_DIR=' "$d/.envrc" | tail -1 || true)"
      if [ -n "$line" ]; then
        val="${line#*CLAUDE_CONFIG_DIR=}"
        val="${val%%[[:space:]]#*}"
        rp-expand "$val"; return 0
      fi
    fi
    [ "$d" = "/" ] && return 0
    d="$(dirname "$d")"
  done
}

function repo-profile() {
  local repo="${1:-}" want have
  [ -n "$repo" ] && [ -d "$repo" ] || { echo "usage: repo-profile.sh <repo path>" >&2; return 2; }
  repo="$(cd "$repo" && pwd -P)"
  want="$(rp-from-envrc "$repo")"
  if [ -z "$want" ] && command -v direnv >/dev/null 2>&1; then
    want="$(rp-expand "$(direnv exec "$repo" printenv CLAUDE_CONFIG_DIR 2>/dev/null || true)")"
  fi
  if [ -z "$want" ]; then echo "unknown -"; return 0; fi
  have="$(rp-expand "${CLAUDE_CONFIG_DIR:-$HOME/.claude}")"
  if [ "$want" = "$have" ]; then echo "same $want"; else echo "other $want"; fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then repo-profile "$@"; fi
