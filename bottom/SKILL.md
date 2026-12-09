---
name: bottom
description: Use when the user explicitly asks to move a task (or several) to the back of the dev/TODO priority queue
argument-hint: "T<id> [T<id> ...]"
---

> `<skills-root>` = this skill's "Base directory" minus its last component; substitute the literal path (`skill-conventions` §9).

Move one or more tasks to the back of `dev/TODO/queue.md` — the explicit
"deprioritize this, work everything else first" override. Mirror image of
`/top`: same mechanics, opposite extreme. Use it for tasks that turned out
less important than their current position implies (a `ccxp` auto-file that
landed too high, a nice-to-have that shouldn't compete with real work).

## Argument

One or more `T<id>`s, space-separated. `/bottom T<id1> T<id2> T<id3>` moves
`T<id1>` to the very last position, `T<id2>` to second-to-last,
`T<id3>` to third-to-last, pulling everything else up —
**first-listed wins the very bottom.** (Same "first argument wins the
extreme slot" contract as `/top`, just the opposite slot.)

**Active repo (`/repo switch`).** With an active-repo pointer set, only a bare `bottom.sh --dry-run` previews that clone's queue; a real run always acts on the cwd repo (a pointer set by another session must never redirect `/drive` or `/new-task`). To change another repo's queue, work from a fresh clone of it, or pass `--repo <path>` explicitly. Never `cd` or check out to get around it.

## Behavior

### 1. Resolve each task

Same resolution and hard-stop rules as `/stage` step 1 — glob
`dev/TODO/T<id>-*.md`, delegate zero-match diagnosis to
`bash <skills-root>/_taskid/in-this-repo.sh "T<id>"`, hard-fail on any ID
that doesn't resolve to a file in this repo's `dev/TODO/`. Do not partially
apply — resolve every ID before touching `queue.md`.

### 2. Reorder `queue.md`

```bash
bash <skills-root>/bottom/scripts/bottom.sh [--dry-run] T<id> [T<id> ...]
```

`bottom.sh` is `<skills-root>/_queue/queue-op.sh bottom` (unit-tested in `tests/queue_op.bats`).

- Resolves every id to a single `dev/TODO/T<id>-*.md` before touching `queue.md` (exit 1 on any miss, nothing written).
- Moves the ids to the back through `_queue/queue.sh` in reverse order, so the first-listed id ends up last. An unqueued id is added and demoted in one step. Queue `[X, Y, Z]`, `/bottom A B` gives `[X, Y, Z, B, A]`.
- Stdout: the confirmation block (new tail), then `CHANGED=0|1` and `UNTRACKED=<paths>`. Exit: 0 ok, 1 unresolvable id, 2 usage.

### 3. Commit, push, and merge

```bash
BRANCH="docs/bottom-$(date +%Y%m%d-%H%M%S)"
bash <skills-root>/_gh/land.sh --branch "$BRANCH" --message "docs(queue): move T<id> [T<id> ...] to the bottom" \
  --title "docs(queue): move T<id> to the bottom" --body "Queue reorder." -- dev/TODO/queue.md
```

`land.sh` (exit 3 = nothing to land; run it before creating a branch if you want no leftover) branches, stages only the listed paths, commits, pushes and prints the PR URL.

Then drive the PR to merge with `/address-pr <number>`. Pure `queue.md`
reorder — lifecycle bookkeeping, not a code change — auto-merges under the
pure status-change carve-out in `dev/branch-merge-policy.md` once standard
gates pass. After merge: `git checkout main && git pull`, delete the local
branch.

### 4. Echo confirmation

Show the script's tail block and add `Landed: PR #<n> merged`.

## What this skill does NOT do

- **Does not write `scheduled:`** or anything else in the task's own frontmatter — it only touches `queue.md`.
- **Does not park or close the task.** A `/bottom`'d task is still open and workable, just deprioritized — if it should stop being actively tracked at all, that's `/todo`'s park/close flow, not this.
- **Is not a rejection of the task's validity.** Use it for "this can wait," not as a substitute for actually deciding a task is wrong/obsolete (park or close it instead).

## When NOT to use `/bottom`

- **The task should be closed or parked**, not just deprioritized — see `/todo`.
- **You just want to see what's last** — read `dev/TODO/queue.md`'s tail directly; no need to reorder anything.

## Cross-references

- `/top` — the mirror-image front-of-queue mover; same mechanics, opposite end
- `/stage` — append-if-missing at the bottom, but does NOT demote an already-queued task (that's this skill's job)
- `/todo` — `list`/`next` read `queue.md`; `sweep` keeps its membership in sync with `dev/TODO/`
