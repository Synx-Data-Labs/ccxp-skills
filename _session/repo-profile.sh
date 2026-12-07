#!/usr/bin/env bash
# _session/repo-profile.sh <repo name> -- print the Claude profile dir (CLAUDE_CONFIG_DIR) a repo belongs to.
#
# The one repo-to-profile resolver (T20261207-874095); callers share it instead of writing a second one.
# Order, first hit wins:
#   1. the map file ${CCXP_REPO_PROFILE_MAP:-<profile dir>/ccxp-repo-profiles.tsv}: lines "<repo name><TAB><profile dir>"
#      (`#` comments and blank lines ignored; `owner/name` and bare `name` both match);
#   2. the repo's own direnv config: the nearest `.envrc` from the repo root upward that sets CLAUDE_CONFIG_DIR
#      (`CLAUDE_CONFIG_DIR=<dir>` or `export CLAUDE_CONFIG_DIR=<dir>`; quotes stripped; leading `~`/`$HOME` expanded;
#      a value that still holds a `$` is not resolvable). The repo root comes from `_repos/repos.sh resolve <name> --any`.
# Prints the dir and exits 0; exits 1 (prints nothing) when the profile cannot be resolved; exit 2 usage.
# Read-only: no writes, no network, never runs the .envrc.

[ -n "${1:-}" ] && [ $# -eq 1 ] || { echo "usage: repo-profile.sh <repo name>" >&2; exit 2; }
name="$1"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
[ -r "$here/profile-dir.sh" ] && . "$here/profile-dir.sh"

expand() {
  local v="$1"
  v="${v%%[[:space:]]#*}"                       # trailing comment
  v="${v%"${v##*[![:space:]]}"}"                 # trailing blanks
  v="${v%$'\r'}"
  v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
  case "$v" in "~"|"~/"*) v="$HOME${v#\~}" ;; esac
  v="${v//\$\{HOME\}/$HOME}"; v="${v//\$HOME/$HOME}"
  case "$v" in /*) ;; *) return 1 ;; esac        # must be absolute
  case "$v" in *'$'*) return 1 ;; esac
  printf '%s' "${v%/}"
}

map="${CCXP_REPO_PROFILE_MAP:-${CCXP_PROFILE_DIR:+$CCXP_PROFILE_DIR/ccxp-repo-profiles.tsv}}"
if [ -n "$map" ] && [ -r "$map" ]; then
  while IFS=$'\t' read -r repo dir _ || [ -n "$repo" ]; do
    repo="${repo%$'\r'}"
    case "$repo" in ''|'#'*) continue ;; esac
    # full names must match; a bare name on either side matches the other side's last component
    if [ "$repo" = "$name" ] || { { [ "${repo#*/}" = "$repo" ] || [ "${name#*/}" = "$name" ]; } && [ "${repo##*/}" = "${name##*/}" ]; }; then
      dir=$(expand "$dir") && { printf '%s\n' "$dir"; exit 0; }
    fi
  done < "$map"
fi

root=$(bash "$here/../_repos/repos.sh" resolve "$name" --any 2>/dev/null) || exit 1
[ -d "$root" ] || exit 1
d="$root"
while [ -n "$d" ]; do
  if [ -r "$d/.envrc" ]; then
    line=$(grep -E '^[[:space:]]*(export[[:space:]]+)?CLAUDE_CONFIG_DIR=' "$d/.envrc" | tail -1)
    if [ -n "$line" ]; then
      val="${line#*CLAUDE_CONFIG_DIR=}"
      dir=$(expand "$val") && { printf '%s\n' "$dir"; exit 0; }
      exit 1
    fi
  fi
  [ "$d" = "/" ] && break
  d="$(dirname "$d")"
done
exit 1
