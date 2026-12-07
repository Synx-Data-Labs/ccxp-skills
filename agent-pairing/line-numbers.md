# Reply line numbers (persona section "Style")

Owner request (2026-12-07): a line number prefix on every ccxp-agent reply line, so the owner can cite a line when replying. Task: T20261207-273253.

## Rules

- **Format**: inline code, right-aligned in 3 characters (7 is two spaces then 7; `105` is not padded). One running counter across replies; it wraps 999 to 1. A citation means the most recent line carrying that number.
- **Who numbers**: the dispatcher, once. Its own prose lines use prefixes reserved with `line-counter.sh reserve <n>` (it prints n ready prefixes in order; reserving a few extra only leaves gaps). The `ledger.sh reply` tail is numbered by piping it through `line-counter.sh number` before pasting, so a line is never numbered twice and `file://` lines stay clickable (the URL follows the prefix after a space).
- **Every rendered line has its own number** (owner feedback, same day: bullets rendered without a number): no nested bullet lists under a numbered line, one numbered line per list item (`105` 1822: group the work threads.), no tables or code blocks in a numbered reply (when unavoidable, `number` gives each row or code line its own number and drops the table separator and fence lines).
- **Colour**: inline code takes the terminal's code colour (check in a real session); markdown has no dim or gray style, so the fallback is the inline-code colour. ANSI escapes are not used.

## Where the counter lives

- `ccxp-line-counter` next to the ledger (`$CLAUDE_CONFIG_DIR/`, or beside `CCXP_LEDGER_FILE`), mode 600, serialized by a lock directory. It survives compaction and restarts; this is a separate file so `ledger.sh` is untouched.
- The text behind a number is the conversation itself. The number only helps in the interactive session that shows it: after a restart that lost the context, numbering continues from the stored counter and the dispatcher falls back to the persisted threads (`threads.md`): a citation it cannot find in context gets one question, never a guess.

## Mixing with other handles

- Thread slugs, task ids and old `n`/`k`/`s` refs never rotate; a line number does. `kind-arm64: 105 yes` means thread `kind-arm64` answered `yes` about line 105.
- Bus replies and job reports the dispatcher relays follow the same rule; several in one turn draw from the same counter.
- Tests: `bats tests/line_counter.bats`.
