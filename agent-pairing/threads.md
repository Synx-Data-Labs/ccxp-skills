# Thread handling for the owner (threads + tasks)

The owner cites two handles: a **thread** (a slug such as `kind-arm64` or `rc-4.8.2`) and a **task** (`T<id>`). A thread is the unit of
discussion: title, state (`open`, `waiting-on-you`, `parked`, `closed`), at most one open question, links (tasks, PRs, jobs, decisions) and a
briefing file. The ledger stores threads and an alias table (schema 4); `hud/scripts/ledger.sh thread ...` is the only writer
(`hud/scripts/ledger-threads.sh`, `hud/scripts/ledger.md`).

## Reply layout (`ledger.sh reply`, `render`)

- Groups, in order: `Waiting on you: (N)`, `Open: (N)`, `Parked: (N)`, then `Unthreaded:`. Closed threads are not shown.
- A thread block: `thread <slug> [<state>] <title>`, then `question:`, `tasks:`, `PRs:`, the briefing `file://` line (or `briefing: MISSING`) and
  the thread's running jobs as indented `r<n> [HH:MM] <title>` rows with their context file.
- `Unthreaded:` holds running jobs with no thread and Next or parked items whose old ref has no alias. A Next item aliased to a thread is that
  thread's question (or folded into it) and is not listed on its own.
- A ledger with no threads prints the old flat Running / Next / Parked layout unchanged.
- `ledger.sh check <file|->` also reports `MISSING thread <slug>`, `EXTRA thread <slug>`, and `NO-BRIEFING thread <slug>`; old refs that resolve
  (item, job or alias) are never `EXTRA`.

## Routing owner answers

- `<handle>: <answer>` lines; several per message. `<handle>` is a slug, a task id linked from exactly one thread, or an old ref.
- No prefix: the answer belongs to `ledger.sh thread default`, the only thread that waits on the owner. Exit 3 (none, or several waiting) means ask
  one line, "which thread?", and list the candidates; never guess.
- Per answered thread run `thread answer <handle>` (clears the question, state `open`, closes the linked Next item), or `thread ask` for a new
  question, `thread state` to park or close. Same tool batch as the reply that shows the change.
- Resolve a cited ref with `thread resolve <ref>` (exit 1 unknown, 3 a task id linked from several threads: ask which).

## Old references (kept for old citations)

- **Reference IDs (before threads)**: every ledger item and status bullet starts with a short unique reference the user can cite, bold, e.g. `1. **n3** Nightly fix: ...`. Prefixes: `n<n>` item under Next (n1, n2, ...), `s<n>` status-update bullet (what happened / results), `r<n>` Running job row, `k<n>` Parked item. Section order: Running, Next, Parked (what `reply` prints; `render` is the older Next-first variant). The old `i<n>` and `a<n>` refs are retired: never issue them again (migrated items may still carry one; cite it as is).
  - **Unique and stable**: each prefix has its own counter that only increases. A number is never reused, even after the item is resolved or removed (Done stays omitted, but its number is not recycled). An item keeps its reference for as long as it stays in the ledger across messages; new items take the next number. `r<n>` is the job number itself (job #64 is `r64`, same as its Agent `description` `#64 ...`). `s<n>` continues across messages: a new reply's bullets get new numbers and old ones are not renumbered.
  - **Survives restarts**: when summarizing or resuming after a restart or compaction, carry the highest number per prefix (including `n`, which continues above the highest `n` seen); on resume continue from the highest reference visible in the transcript or summary.
  - **Citations**: when the user cites a reference (`n3`, `k2`, `r64`), resolve it against the latest ledger; if it does not exist or is ambiguous, ask which item they mean.

The `n`, `s` and `k` counters keep running after threads exist, so an old ref is never issued twice; aliases map old refs to threads
(`thread alias`, `thread migrate`).

## Grouping threads

- `thread migrate` seeds one thread per Next and parked item, so related items start apart. Group them with `thread merge <from> <into>` (links, aliases and
  running jobs move; `<from>` stays as an alias, so its old refs and slug keep resolving). When both threads hold an open question the target's is
  kept and a warning names the dropped one: answer or move it first.
- `thread link <handle> task|pr|job|decision <value>` adds a task, PR, job or decision to a thread; a job belongs to one thread at a time.

## Migration and rollout

- Steps: `thread migrate --dry-run` lists the threads it would seed from Next and parked items; `thread migrate` writes them (idempotent); then
  `thread merge` groups related ones and `thread set <handle> --context <abs path>` adds missing briefings (`check` fails `NO-BRIEFING` until then).
  Run it only when the owner asks, and never test it on the live ledger: use a copy (`CCXP_LEDGER_FILE=<copy>`).
- Slack transport for threads is a separate later task; the grouped reply is the contract it will reuse.
- Persona changes reach a session through the persona refresh (`persona-refresh.md`); the schema bump keeps a `.bak` of the ledger.
