---
name: repo
description: Use when the user explicitly asks to list, scan for, find or point ccxp at another repo (the backlog and queue it looks at), or to show or clear that pointer
argument-hint: "switch [<name>|--clear] | scan [path] | list | active"
---

Know which repos exist next to this one. Registry and cache live in the user's config dir; the work is done by bundled scripts.

> `<skills-root>` = this skill's "Base directory" minus its last component; substitute the literal path (`skill-conventions` §9).

All deterministic parts are in `<skills-root>/repo/scripts/repo.sh` (over the `_repos/` lib, tested by `tests/repos.bats`). Keep cwd on the working repo; never `cd` into another repo. `switch` points lookups elsewhere without moving cwd.

## Argument

- `switch <name>`: resolve a repo by name, `owner/name` or alias and set the **active repo** pointer. The working directory does not change.
- `switch` (no target) or `switch --clear`: reset the pointer, lookups use the current repo again.
- `active`: show the pointer.
- `scan [path]`: find repos and write the registry. No path: the siblings of the current repo plus every remembered root. Flags: `--depth N`, `--all` (display only), `--roots a:b` (one call).
- `list`: registered repos with branch, dirty state, open-task count and top queue line; the current repo is marked `*`, and the last line names the active pointer when one is set. Bare `/repo` does this.
- Anything else: print this list and stop.

## Workflow: `switch`

The pointer is one absolute path in `<profile dir>/state/ccxp-active-repo` (mode 600, per Claude Code profile; `_repos/active.sh`). It re-points ccxp's backlog and queue lookups; it is not a directory change, a checkout or a fetch.

1. Run `bash <skills-root>/repo/scripts/repo.sh switch <name>` (quote a name with spaces). Matching is case-insensitive over name, `owner/name` and aliases; the first tier with a hit wins (exact, unique prefix, unique substring, subsequence) and is never widened.
2. Exit 0: show the output as is (`Active repo: <path>`). Do not run `cd`, `/cd` or `git checkout`, and do not tell the user to. Say that the working directory is unchanged and that lookups now read that clone: the HUD queue cell, `/todo list` and `/todo next`, `/stage`, `/top` and `/bottom` as dry runs, and the dispatcher's repo-state lookups.
3. Mutating work (`/drive`, `/stage`, `/top`, `/bottom`, `/todo sweep`, `/autopilot`) still acts on the repo of the session cwd, never on the pointer. `/stage`, `/top` and `/bottom` only preview (`--dry-run`) against the pointer; a real run always acts on the cwd repo. For another repo's queue use a fresh clone (`/drive` Phase 1.5) or `--repo <path>`.
4. Exit 3 (ambiguous): the output lists candidates as `path`, `name`, `slug`, `branch tasks`. Ask with `AskUserQuestion` (at most 4 candidates plus Other), then re-run `switch` with the chosen absolute path.
5. Exit 4 (no match): say so and suggest `/repo scan`. Exit 5 (path not in the registry): suggest `/repo scan`. Exit 6: the registry file is malformed; show the message, do not rewrite the file. Never guess a repo.
6. If the output says "Already in <path>", the target is the cwd repo: the pointer was cleared (it is the default); stop.
7. `switch` with no target, or `--clear`, resets the pointer. A pointer whose folder is gone is ignored with a note; every reader then falls back to the cwd repo.

## Workflow: `active`

Run `bash <skills-root>/repo/scripts/repo.sh active` and show the output (`Active repo: <path>` or `none`).

## Workflow: `scan`

1. Run `bash <skills-root>/repo/scripts/repo.sh scan [args]` (quote a path that contains spaces) and show the output as is.
2. Exit 2 means nothing to scan (not inside a git repo and no path): ask for a path, do not guess one.
3. Exit 6 means the registry file is malformed: show the message; do not delete or rewrite the file yourself.
4. If the user then wants a repo that is missing from the table, say what makes a folder count (a git repo with a `dev/TODO/` directory) and offer `scan --all` to see every git repo.

## Workflow: `list`

1. Run `bash <skills-root>/repo/scripts/repo.sh list [--json] [--fresh]` and show the output as is.
2. Counts come from a cache up to 10 minutes old; offer `--fresh` when the user doubts a number.
3. If it says the registry is empty or scanned folders changed, suggest `/repo scan`.

## Important Notes

- `switch` only writes the pointer file. It never changes the working directory or the conversation's repo, and never runs `cd`, `/cd`, `git checkout`, `git fetch` or any claim.
- Read-only lookups of the pointed-at repo use `git -C <path>`, `git show origin/<default>:<path>` and plain file reads of `<path>/dev/TODO`.
- Consumers: `_repos/active.sh` (`active-get`, `active-queue-dir`) is the one reader; `todo-list.sh`, `todo-next.sh` (interactive use only: `--skip-gated`, `--check`, `--ids`, `--tier` and `--exclude`, which `/drive` and `/autopilot` use, ignore it), `queue-op.sh` dry runs, `hud-data.sh` (queue cell, tagged `active_repo`) and the ccxp-agent dispatcher ("Repo context per job", "Repo freshness").
- Read-only toward every repo: the scripts only read, and you must not run `cd`, `git checkout`, `git fetch` or any claim in another repo.
- Mutating work in a repo other than the one this session started in is never done in-session. Use a fresh clone or a detached job (`/drive` Phase 1.5).
- Every repo is assumed to belong to the same org and GitHub account as the current one; nothing here probes or switches accounts.
- The HUD shows the current repo's identity; only its queue cell follows the pointer. The cell reads the active clone's `origin/<default>` and keeps its existing rate-limited detached `git fetch origin <default>` (it writes only inside `.git`, as for the cwd repo); it never touches the working tree.
