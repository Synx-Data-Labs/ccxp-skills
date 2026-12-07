#!/usr/bin/env bash
# repo-profile.sh <repo path>: which Claude profile does the repo resolve to, compared with this session's?
# Read-only, no network. Prints one line `<same|other|unknown> <repo profile dir or ->` and exits 0
# (exit 2 = usage). Resolution, first hit wins:
#   1. the nearest `.envrc` at or above the repo that sets CLAUDE_CONFIG_DIR (plain or `export`,
#      $HOME / ${HOME} / ~ expanded; `source_up` chains are covered by walking up)
#   2. `direnv exec <repo> printenv CLAUDE_CONFIG_DIR` when direnv exists and the repo is allowed
# The session's own profile is CCXP_PROFILE_DIR (_session/profile-dir.sh). Trailing slashes are ignored.
set -euo pipefail

[ -r "$(dirname "${BASH_SOURCE[0]}")/../../_session/profile-dir.sh" ] && . "$(dirname "${BASH_SOURCE[0]}")/../../_session/profile-dir.sh"

function rp-expand() {
  local v="${1:-}"
  v="${v%$'\r'}"
  v="${v%%[[:space:]]#*}"
  v="${v%"${v##*[![:space:]]}"}"
  v="${v%;}"
  v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
  v="${v//\$\{HOME\}/$HOME}"; v="${v//\$HOME/$HOME}"
  # shellcheck disable=SC2088 # literal tilde match on purpose
  [[ "$v" == "~" || "$v" == "~/"* ]] && v="$HOME${v#\~}"
  while [[ "$v" == */ && "$v" != "/" ]]; do v="${v%/}"; done
  # a value we cannot resolve statically (variables, command substitution, relative path) is unknown
  if [[ "$v" == *'$'* || "$v" == *'`'* || "$v" == *'('* || "$v" != /* ]]; then v=""; fi
  printf '%s' "$v"
}

# direnv loads the nearest .envrc at or above the repo; a parent only counts through `source_up`.
function rp-from-envrc() {
  local d="$1" line
  while :; do
    while [ ! -r "$d/.envrc" ]; do
      [ "$d" = "/" ] && return 0
      d="$(dirname "$d")"
    done
    line="$(grep -E '^[[:space:]]*(export[[:space:]]+)?CLAUDE_CONFIG_DIR=' "$d/.envrc" | tail -1 || true)"
    if [ -n "$line" ]; then rp-expand "${line#*CLAUDE_CONFIG_DIR=}"; return 0; fi
    grep -qE '^[[:space:]]*source_up' "$d/.envrc" || return 0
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
  have="$(rp-expand "${CCXP_PROFILE_DIR:-}")"
  if [ -z "$have" ]; then echo "unknown $want"; return 0; fi
  if [ "$want" = "$have" ]; then echo "same $want"; else echo "other $want"; fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then repo-profile "$@"; fi
