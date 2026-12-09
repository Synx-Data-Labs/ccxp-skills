#!/usr/bin/env bash
# active.sh — the active-repo pointer behind `/repo switch` (T20261209-117117).
#
#   active.sh get | set <path> | clear | file
#
# `/repo switch` never changes the working directory. It writes one absolute
# path to a per-profile state file; backlog and queue lookups (HUD queue cell,
# /todo list|next, /stage|/top|/bottom dry runs, the ccxp-agent dispatcher) read
# it and look at that clone with `git -C <path>` / `<path>/dev/TODO` instead of
# the session cwd. Nothing here cd's, checks out, fetches or writes into the
# pointed-at repo; the only write is the pointer file (mode 600, temp + mv).
#
# File: ${CCXP_ACTIVE_REPO_FILE:-<profile dir>/state/ccxp-active-repo}
# (profile dir: _session/profile-dir.sh). No profile dir and no override = no
# pointer: every reader falls back to the cwd repo. Sourceable; bash 3.2 safe.
#
# active-get exit: 0 valid pointer (path on stdout) | 1 none | 3 stale (the
# folder is gone or is no longer a repo with dev/TODO; message on stderr,
# nothing on stdout, so readers fall back to cwd).

# shellcheck source=/dev/null
[ -r "$(dirname "${BASH_SOURCE[0]}")/../_session/profile-dir.sh" ] && . "$(dirname "${BASH_SOURCE[0]}")/../_session/profile-dir.sh"

function active-file() {
  if [ -n "${CCXP_ACTIVE_REPO_FILE:-}" ]; then printf '%s\n' "$CCXP_ACTIVE_REPO_FILE"; return 0; fi
  [ -n "${CCXP_PROFILE_DIR:-}" ] || return 1
  printf '%s/state/ccxp-active-repo\n' "$CCXP_PROFILE_DIR"
}

function active-get() {
  local f p
  f="$(active-file)" || return 1
  [ -f "$f" ] || return 1
  IFS= read -r p <"$f" || true
  [ -n "$p" ] || return 1
  if [ -d "$p/dev/TODO" ] && [ -e "$p/.git" ]; then printf '%s\n' "$p"; return 0; fi
  printf 'repo: the active repo pointer is stale (%s); ignoring it, run /repo switch\n' "$p" >&2
  return 3
}

# active-set <path> — path must be a git repo with dev/TODO/; stored physical.
function active-set() {
  local want="${1:-}" abs f dir tmp
  [ -n "$want" ] || { printf 'repo: active-set needs a path\n' >&2; return 2; }
  abs="$(CDPATH='' cd -P -- "$want" 2>/dev/null && pwd -P)" || { printf 'repo: not a folder: %s\n' "$want" >&2; return 4; }
  if [ ! -d "$abs/dev/TODO" ] || [ ! -e "$abs/.git" ]; then
    printf 'repo: %s is not a repo with dev/TODO/\n' "$abs" >&2
    return 5
  fi
  f="$(active-file)" || { printf 'repo: no profile dir; cannot store the active repo\n' >&2; return 6; }
  dir="${f%/*}"
  mkdir -p "$dir" || return 6
  tmp="$(umask 077 && mktemp "$dir/.active-repo.XXXXXX")" || return 6
  printf '%s\n' "$abs" >"$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$f"
}

function active-clear() {
  local f
  f="$(active-file)" || return 0
  [ -e "$f" ] || return 0
  rm -f "$f"
}

# active-differs-from-cwd <path> — 0 when <path> is not the git toplevel of $PWD.
function active-differs-from-cwd() {
  local top
  top="$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null || true)"
  top="$(CDPATH='' cd -P -- "$top" 2>/dev/null && pwd -P)" || top=""
  [ "$top" != "$1" ]
}

# active-queue-dir — what a backlog reader uses as its repo root: the valid
# pointer when it names a repo other than the cwd's, else ".". Never fails.
function active-queue-dir() {
  local p
  p="$(active-get 2>/dev/null)" || { printf '.\n'; return 0; }
  if active-differs-from-cwd "$p"; then printf '%s\n' "$p"; else printf '.\n'; fi
}

function active-main() {
  case "${1:-}" in
    get) shift; active-get "$@" ;;
    set) shift; active-set "$@" ;;
    clear) active-clear ;;
    file) active-file ;;
    *) printf 'usage: active.sh get | set <path> | clear | file\n' >&2; return 2 ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  set -euo pipefail
  active-main "$@"
fi
