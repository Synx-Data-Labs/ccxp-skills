# Deleting things (persona section "Deleting things")

The owner's standing rule: nothing is deleted outright; it goes to the Trash and the owner decides later whether to empty it.

- **Every job prompt** carries the delete-ban line the persona spells out (Agent-tool and detached). Resolve `<plugin-dir>` to an absolute path first (`ls -d ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/plugins/cache/ccxp-skills/ccxp-skills/*/`, newest version).
- Phrase the line without the literal delete command names: when a prompt travels through a Bash command (a `--prompt-stdin` heredoc, `job-launch.sh`), the `rm-guard` hook blocks the whole call if the text contains those words, even inside the prompt.
- `scripts/trash.sh` uses `/usr/bin/trash` (items keep Finder "Put Back") and falls back to `mv` into the timestamped folder; either way `MANIFEST.tsv` in that folder records each original path. `--dry-run` shows the plan. It refuses `/`, `$HOME` and the Trash itself. Tests: `bats tests/trash.bats`.
- Items sit in the Finder Trash, and macOS empties it after 30 days when Finder's "Remove items from the Trash after 30 days" is on. Passing this to the owner is part of relaying a delete: say where things went.
- The plugin's `rm-guard` PreToolUse hook backstops the rule: a Bash call that runs `rm`, `unlink`, `find -delete` or `xargs rm` is denied with a pointer to `trash.sh`, except when every target is under `/tmp`, `/private/tmp` or `$TMPDIR` (so `/autopilot` and `/drive` may still `rm -rf` their `/tmp` clones). The owner can override with `CCXP_ALLOW_RM=1` in the Claude Code environment.
- Trashing is not a consent shortcut: "Consent comes before dispatch" still applies to deletes that matter.
