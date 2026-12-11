# ccxp-skills

> **Development has moved.** This repository is no longer actively developed.
> Development continues at <https://github.com/xinzweb/ccxp-skills>, with full
> history and the same version series. File issues and PRs there. To install,
> use `xinzweb/ccxp-skills` as the marketplace source.

Shared Claude Code skills for the ccxp-family workflow suite (task
lifecycle, PR automation, CI/RCA, retros) plus general-purpose dev-tool
skills — maintained in one place and used across every repo on a given
machine. Split out of a private company repo so any team can adopt it with
no company-specific dependency: every skill here is either fully generic
or config-driven via environment variables with no baked-in default.

## Install

This repo is a Claude Code plugin *and* its own single-plugin marketplace,
so `/plugin` can install all 57 skills in one step:

```
/plugin marketplace add Synx-Data-Labs/ccxp-skills
/plugin install ccxp-skills@ccxp-skills
```

Update later with `/plugin update ccxp-skills` (the persona refreshes automatically; auto-update: `/plugin` marketplace toggle or `extraKnownMarketplaces.ccxp-skills.autoUpdate`), and remove with
`/plugin uninstall ccxp-skills`. `/plugin` manages the clone for you.

The skills live at the repo root rather than under `skills/`, which the
manifest declares via `"skills": "."`. That keeps each skill a sibling of
the shared libs (`_gh/`, `_session/`, `_taskid/`, `_ipm/`, `_docs/`,
`_repos/`, `_journal/`), so the `../_gh/gh.sh`-style references inside the skills
resolve correctly under a plugin install.

`_gh/git.sh` (see [Shared helpers](#shared-helpers-_name) below) wires its
own repo-local git credentials on every invocation — nothing to do.
The `ccxp-hud` mod (`hud/README.md`) replaces the retired `statusline-setup`
skill, so there is no `statusLine.command` to wire. The one optional manual
step is registering the timestamp-only `UserPromptSubmit` hook behind the
HUD's `lastat` field; see "Last-input hook" in `hud/README.md`.

## Prerequisites

A one-time, machine-global setup that every consumer repo on the machine
shares:

- **Skills installed** — this repo cloned (see [Install](#install)).
- **`~/.claude/.env`** — shared config, loaded by skill scripts before any
  repo-local `.env`. `chmod 600` it and keep it out of every repo (it's
  machine-global). Every variable below is **optional** with a documented
  graceful-degrade — nothing here is required just to use the suite:
  - `SLACK_WEBHOOK_URL` / `SLACK_WEBHOOK_URL_<NAME>` — incoming webhooks for
    the `slack` skill's channels; `<NAME>` maps to `--channel <name>`
    (uppercased). See `slack/SKILL.md`. `SLACK_WEBHOOK_URL_DEV` is also what
    `/ccxp`, `/retro` and `/ipm` post through when the Slack MCP tool is
    unavailable (headless cron); a failed post is logged, never silent.
  - `CCXP_SLACK_CHANNEL` — the one channel every daily-ccxp Slack use
    targets (e.g. `#claude-notification`): `slack-check-reply` standup
    polling, the `ccxp` standup, and `retro` Phase 6. Unset degrades to a
    one-line skip note (or an interactive prompt for `retro`). Optional
    per-use overrides, which win when set: `SLACK_STANDUP_CHANNEL`
    (standup / `slack-check-reply`) and `RETRO_SLACK_CHANNEL` (`retro`).
    `SLACK_STANDUP_CHANNEL_ID` is the standup channel's raw ID for the cron
    read-back (`webapi.sh thread-replies`); unset makes that read-back
    `UNVERIFIED`. `ccxp` posts to no channel it is not configured for
    (`ccxp/scripts/ritual-job.sh channel`, exit 3): the post stops with
    `not configured` rather than using a default.
    The webhook fallback (`slack-fallback.sh`) still routes through
    `SLACK_WEBHOOK_URL_DEV`, which is bound to its own channel.
  - `SLACK_BOT_TOKEN` / `SLACK_AUTOMATION_ALERTS_CHANNEL_ID` — bot-token
    Slack Web API access (`_slack/webapi.sh`, no MCP), currently used by
    `ccxp`'s 1.2.2a RCA-in-thread reply (`labrun-rca`/`slack-check-reply`
    still call MCP Slack tools as of this writing — same underlying need,
    rewrite pending as a follow-up on T20261001-319589); `_CHANNEL_ID` is
    the raw channel ID (e.g. `C0ALGAPRCA3`), not a
    name — a bot token can't resolve names the way the retired MCP search
    could. Unset degrades to a one-line skip note (see `ccxp/SKILL.md`
    1.2.2a, `_slack/README.md`). See T20261001-319589.
  - `PROJECT_OWNER` / `PROJECT_NUMBER` — the org login + Project V2 number
    that `_session/_lib.sh` mirrors task status onto. Unset means the
    Project-board mirror is a silent no-op — the task file's own `status:`
    frontmatter stays the source of truth regardless.
  - `SESSION_TOKEN` / `PROJECT_PAT` / `GH_TOKEN` — one of these must carry a
    token with org-level `Projects: Read and write` for the Project-board
    mirror above to work.
  - `ATTRIBUTION_CRONTAB_CCXP_PATHS` — colon-separated clone path(s) treated as
    the automation/cron (ccxp) clones (vs. interactive) for the daily
    standup's attribution table. Unset means every location classifies as
    interactive — cosmetic only, never a functional failure. Deprecated:
    the old name `ATTRIBUTION_CCXP_PATHS` is still read as a fallback (the
    new name wins).
  - `METRICS_OWNER` / `METRICS_REPOS` — the org + space-separated repo list
    `retro` Phase 4d reads `dev/quality/metrics.jsonl` scoreboards from.
    Unset/empty means Phase 4d reports "no scoreboard reachable" and skips.
  - `KNOWN_SIBLING_REPOS` — comma-separated sibling repo names
    `repo-conventions/scripts/lint_refs.py` treats as "foreign" for bare
    reference qualification. Unset/empty is a no-op.
- **`gh` CLI authenticated** — `gh auth login`. Skills invoke `gh` via
  `_gh/gh.sh`, which auto-selects the account with access to the current
  repo (so multi-account machines work).
- **Python 3 + PyYAML** — `pip install pyyaml`. Used by `repo-conventions`'
  task-frontmatter lint and the `sync-tasks` / `lint-tasks` actions.

Per-repo CI secret (set in each repo's GitHub settings, not locally):

- A PAT with repo access + org `Projects: Read and Write`, for the
  `sync-tasks` action's `project-pat` input (name it whatever your org's
  secret-naming convention prefers — see `actions/sync-tasks/README.md`).

## Skills included

### Task lifecycle & PR automation (ccxp-family core)

| Skill | Purpose |
|-------|---------|
| `ccxp` | Day-or-week orchestrator — daily standup, Monday IPM, focused work, Friday retro |
| `autopilot` | `/autopilot on\|off\|pause\|resume\|status\|config` — keep running `/drive` in the background until switched off; Slack once when nothing is drivable, retry later; `config` shows or sets the daily caps, idle retry and `max_dop` (how many `/drive` cycles run at once, 3-16, default 3, each in its own clone on a different task, behind a free-memory and load guard) and `reserved_slots` (0-8, default 2: slots kept for urgent work, so routine picks fill `max_dop` minus `reserved_slots`) |
| `drive` | Pick ONE task, drive it to done — recurse into blockers, never switch laterally |
| `todo` | List open tasks, pick the next actionable, reorder/clean up the backlog |
| `claim` | Claim/check/release a task outside the full `/drive` loop |
| `epic` | `status`/`refresh`/`drive` a standing epic in `dev/EPICS/` — `drive` runs its member tasks one at a time via `/drive` (user-invoked; merges PRs) |
| `stage` | Ensure a task is present in `dev/TODO/queue.md` |
| `migrate-task` | Move a task file (and its `queue.md` entry) from one repo's `dev/TODO/` to another's |
| `top` / `bottom` | Move a task (or several) to the front/back of the priority queue |
| `eta` | Projected finish time for the current (or an explicit) task — elapsed vs. remaining estimation |
| `bus` | Send, read and handle notes between Claude Code sessions on different accounts (profiles) on one machine, through `_bus/bus.sh` |
| `new-task` | File a new task to the `dev/TODO` backlog |
| `support` | Track a customer-reported GitHub issue as a staged `support` task (intake only, posts nothing) |
| `incept` | Adversarial frontier-round interview of a task/plan before implementation; the `/ipm` step 3 pre-IPM design pass |
| `gcpr` (alias `land`) | Commit & push uncommitted changes, open a PR, hand off to `address-pr` |
| `address-pr` | Address PR review comments, verify CI + hard gate, merge or notify |
| `cleanup-branch` | Post-merge branch cleanup — a specific branch, a PR-merge sweep, or a bulk prune |
| `retro` | Weekly retrospective — metrics, analysis, action items |
| `memory-to-skill` | Review the current clone's auto-memory, prune stale entries, codify recurring ones into a skill/doc/hook |
| `rca` | Diagnose/classify/track root cause for a failed GitHub Actions run |
| `labrun-rca` | RCA a failed run announced in Slack (permalink, channel id + ts, or run id), reply in the thread |
| `design-score` | Deterministic 0–100 structural score gating a design doc's Phase 2 → Phase 3 |
| `quality-probe` | Measure code quality on a task's touched files, record to `dev/quality/metrics.jsonl` |
| `journal-compact` | Compact a month of `dev/JOURNAL/` into a digest |
| `repo-conventions` | CLAUDE.md/guidelines.md structure, `dev/` TODO lifecycle, conventions lint, branch-policy switch, and `setup` — bring a repo fully online in one pass |
| `repo` | List or scan for the repos on this machine (git repos with a `dev/TODO/`), or `switch <name>` to point ccxp's backlog and queue lookups at another clone (no `cd`; `switch --clear` resets) |
| `skill-conventions` | Conventions for authoring a SKILL.md in this suite |

### Notification & integration

| Skill | Purpose |
|-------|---------|
| `slack` | Send a Slack notification to a configured channel |
| `routine` | List, run, enable and report configured routines |
| `nightly-check` | Find failed nightly runs of the last day and run `/rca` or `/labrun-rca` per run |
| `nightly-rca` | Read-only investigation of a red nightly whose cause may be a moved upstream input; writes a fixed-structure briefing |
| `slack-check-reply` | Check replies on escalation/standup Slack threads |
| `email-triage` | Triage the Gmail inbox — summarize, surface the top action item |
| `inbox-clean` | Archive, label and draft replies for review in the Gmail inbox; never sends |
| `1password-env-setup` | Bootstrap a repo's `.env` via `op inject`, plus a content-hash `.envrc` and a standalone `refresh-env` helper |
| `secrets-check` | Pre-PR secret-handling check: runs the repo's `scripts/lint-secret-handling.sh --diff` and reports masked findings |

### General-purpose utility

| Skill | Purpose |
|-------|---------|
| `verify-site` | Local preview + automated test-plan checks for a site PR |
| `help-net` | Triage traveler network issues on macOS (GFW, throttle, MTU, DNS, VPN) |
| `md-to-pdf` | Convert markdown to PDF with scaled images, CJK support |
| `proof-read` | Sentence-level consistency check for markdown (term drift, undefined jargon, CN↔EN) |
| `translate-patent` | Translate a patent DOCX from Chinese to English |

### Cloudflare developer platform

| Skill | Purpose |
|-------|---------|
| `cloudflare` | Workers, Pages, storage, AI, networking, security, IaC — general Cloudflare development |
| `cloudflare-email-service` | Transactional email sending + routing on Cloudflare |
| `cloudflare-one` | Zero Trust / SASE — Access, Gateway, WARP, Tunnel, DLP, CASB |
| `cloudflare-one-migrations` | Migration assessments from other VPN/SASE stacks to Cloudflare One |
| `agents-sdk` | Build stateful AI agents on Workers (Agents SDK) |
| `durable-objects` | Stateful coordination, RPC, SQLite storage, alarms on Durable Objects |
| `sandbox-sdk` | Sandboxed code execution (interpreters, CI/CD, untrusted code) |
| `turnstile-spin` | End-to-end Turnstile (CAPTCHA) setup in a project |
| `workers-best-practices` | Review/author Workers code against production best practices |
| `wrangler` | Cloudflare Workers CLI reference for deploy/dev/manage across all bindings |
| `web-perf` | Core Web Vitals / performance audit via Chrome DevTools MCP |

### Ask-first skills (model-invoked, user-approved)

`autopilot`, `memory-to-skill`, `agent-pairing`, `cleanup-branch`, `epic` and `to-task` are model-visible, but the plugin's `hooks/skill-ask.sh` PreToolUse hook (matcher `Skill`) makes Claude Code prompt you before the model may run them. Typed `/skill` is unaffected. Edit `hooks/ask-skills.txt` to change the list. Headless `-p`, `dontAsk` and dispatched sub-agents cannot answer the prompt, so the call is denied there. Every other skill is model-invocable with no prompt.

### Delete guard (`rm-guard` hook)

The plugin's `hooks/rm-guard.sh` PreToolUse hook (matcher `Bash`) backs the "nothing is deleted outright" rule: it denies a Bash call that deletes files and tells the agent to run `agent-pairing/scripts/trash.sh <paths>` instead (items go to `~/.Trash`, with a `MANIFEST.tsv`) and to list what it moved. The command is tokenized by a small shell lexer (`hooks/rm-guard.py`), not grepped.

- **Blocked:** `rm`, `unlink`, `find ... -delete`, `find ... -exec rm`, `xargs rm`, also as `/bin/rm`, `command rm`, `sudo rm`, `\rm`, and inside `&&`, `;`, `|`, `$( )`, backticks, `( )`, `bash -c '...'`, `eval`, `trap`, and a heredoc or pipe fed to a shell.
- **Not blocked:** `git rm`, `docker rm`, `npm rm`, `kubectl delete`, `rmdir`, and the word `rm` as data (quoted strings, `echo`, `grep`, commit messages).
- **Allowed without trashing:** every target resolves strictly under `/tmp`, `/private/tmp` or `$TMPDIR` (simple `VAR=/tmp/x`, `cd`, `~`, `$TMPDIR` and `$(mktemp -d)` are followed; `..` and symlinks are resolved). A target the hook cannot resolve (`$(...)`, unknown `$VAR`, braces, `xargs` stdin) counts as outside temp.
- **Fails open:** an unparsable command, a missing `python3` or an analyzer error allows the call and prints one `rm-guard:` line on stderr.
- **Override:** set `CCXP_ALLOW_RM=1` in the environment of the Claude Code process (for example the `env` block of `settings.json`, or the shell that starts `claude`). An inline `CCXP_ALLOW_RM=1 rm ...` in the command does not count.
- **Scope:** a backstop for the common paths, not a sandbox. `bash script.sh`, `python -c 'shutil.rmtree(...)'`, `git clean` and similar still delete. Hooks load at session start: after `/plugin update`, start a new session.

### Secret guard (`secret-guard` hook)

The plugin's `hooks/secret-guard.sh` PreToolUse hook (matcher `Bash`, next to `rm-guard`) denies a Bash call whose command line carries a secret and tells the agent the safe form (stdin, `--token-file`, `op run`, `op inject`). The analysis is in `hooks/secret-guard.py`; the deny message masks any matched value to a few characters plus `...` and never echoes it.

- **Blocked rules:** `token-literal` (ghp_/github_pat_/xox*-/AKIA/private key/Slack webhook, `SECRET_NAME=<long literal>`), `cmdline-secret` (`--token <v>`, `--password <v>` outside quoted text, `mysql -pVALUE`, `password=<v>`, `curl -u user:pass`, `docker login -p`, `user:pass@` URL, `gh secret set --body`), `echo-secret` (echo/printf of a secret variable with no pipe or redirect), `env-dump` (bare `env`/`printenv`, `printenv SECRET_NAME`, `env | grep token`, `cat .env`), `set-x-secret` (`set -x`/`bash -x` and a secret variable in the same command line; narrower than the repo lint, which looks at a whole script).
- **Allowed:** `op run -- cmd`, `cmd <<< "$VAR"`, `echo "$VAR" | cmd`, `--token-file <path>`, `cat .env.tpl`, bare `-p` flags such as `mkdir -p`.
- **Rule ids** mirror the header of the hub repo's `scripts/lint-secret-handling.sh`; `tests/secret_guard_rules.bats` checks them against the vendored `tests/fixtures/lint-secret-handling.header` (refresh it by hand when the hub script's rule ids change).
- **Allow-list:** `.secret-guard-allow` at the git toplevel, honoured only when tracked and unmodified (the agent cannot write itself a pass), one `rule-id:command-glob:reason` per line (rule id up to the first colon, reason after the last, so the glob may contain colons; reason mandatory; glob matched against the whole command, `*` crosses spaces). Each hit is logged like an override.
- **Fails open:** missing `python3`, an analyzer error or unparsable input allows the call with one `secret-guard:` line on stderr.
- **Override:** set `CCXP_ALLOW_SECRETS=1` in the environment of the Claude Code process. The call is allowed and one line (UTC time and rule ids, never the command) is appended to `${CCXP_SECRET_GUARD_LOG:-$HOME/.claude/secret-guard-overrides.log}`.
- **Scope:** a backstop for the common paths on the command string, not a sandbox: a script file, a value read from a file you wrote, or an encoded value is not seen. Hooks load at session start. The `/secrets-check` skill is the whole-diff counterpart before a PR.

### Terms hook (ccxp-agent acronym memory)

The plugin's `hooks/terms-hook.sh` (UserPromptSubmit, read-only) tells the model which of your acronyms from `wtf.json` ("where to find", terms lowercase, several meanings per term are fine; a legacy `terms.json` is migrated on first use) or the repo's `.claude/rules/glossary.md` a prompt uses, and how to record one you just defined ("root cause analysis (RCA)"). It is silent unless a term matches. Details: `agent-pairing/terms.md`.

The plugin's `hooks/persona-check.sh` (SessionStart `startup` and UserPromptSubmit) keeps the installed `agents/ccxp-agent.md` in step with the plugin: after a `/plugin` update it runs the bundled `agent-pairing.sh update` once (timestamped `.bak` kept) and says so. There is no manual update command. Off switch: `CCXP_PERSONA_AUTO_REFRESH=0`. Details: `agent-pairing/SKILL.md`.

## Reference docs

Canonical cross-repo docs at this repo's root (peers, not skills) —
reference these from each consumer repo's `dev/guidelines.md` rather than
copying them per-repo:

- [`lifecycle.md`](lifecycle.md) — task lifecycle: status flow, ID format,
  blocking, creating/working/completing procedures.
- [`gotchas.md`](gotchas.md) — hard-won operational gotchas.
- [`glossary.md`](glossary.md) — canonical definitions of coined terms &
  acronyms (looked up by `/proof-read`'s undefined-jargon check).
- [`engineering-standards.md`](engineering-standards.md) — the code/design
  quality bar (TDD, test-driven refactoring, shared-lib design, quality
  metrics); gated by `design-score`, measured by `quality-probe`.
- [`secrets-management.md`](secrets-management.md) — the generic half of a
  secrets-management policy (automation tiers, adding a new secret). Author
  your own account-structure and vault-map sections to match your org —
  this doc deliberately omits that org-specific half.

## Developing

Edits to `<skill>/SKILL.md` take effect immediately in every consumer
repo — it's a real checkout, not a read-only cache. When ready, commit +
push here; other machines pick up changes with `git pull`, or with
`/plugin update ccxp-skills` where the repo is installed as a plugin.

`.claude-plugin/plugin.json` declares `"skills": "."`, so the plugin's
skill root is the repo root rather than a `skills/` subdirectory. That is
deliberate: each skill sits beside the shared libs (`_gh/`, `_session/`,
`_taskid/`, `_ipm/`, `_docs/`, `_journal/`, `_queue/`) and reaches them through
`../_gh/gh.sh`-style relative references. Moving the skills under
`skills/` would break every one of those and the symlink installer with
them. `.claude-plugin/marketplace.json` makes the repo its own
single-plugin marketplace, which is why `/plugin marketplace add` takes
the repo slug directly.

## Adding a new skill

1. Create `<name>/SKILL.md` at the repo root with proper frontmatter
   (`name`, `description`, `argument-hint`)
2. Commit + push
3. Other machines: `git pull`, or `/plugin update ccxp-skills`

No manifest edit is needed — `"skills": "."` means any root directory
containing a `SKILL.md` is picked up automatically, by both install
paths. The frontmatter `name` is what the skill is invoked as, so keep it
equal to the directory name. Verify with `claude plugin validate .`, and
`claude plugin details ccxp-skills` once installed to see the component
inventory and its token cost.

## Skill scripts

If a skill needs helper scripts (bash, python, etc.), put them under
`<skill>/scripts/` and reference them from `SKILL.md` by a path relative
to this skill's own directory (the harness prints that directory as "Base
directory for this skill" when the skill loads — resolve against it, not
against whatever the consumer repo's cwd happens to be):

```bash
bash ../<name>/scripts/<script>.sh <args>
```

There is no absolute path that works under every install method — a
plugin-cache install's path is version-pinned and moves on every
`/plugin update`, and the script runs against an arbitrary consumer
repo's cwd, not this repo's. Scripts must:

- Discover the consumer repo from cwd via
  `bash ../_gh/gh.sh repo view --json nameWithOwner --jq .nameWithOwner`
  — never hardcode `owner/repo`.
- Resolve sibling shared-lib scripts from *within* a script itself via
  `dirname "${BASH_SOURCE[0]}"`, never a hardcoded path — this is what
  makes the script's own invocations robust regardless of caller cwd
  (see `_taskid/in-this-repo.sh` for the pattern).
- Accept a `REPO` env var override for explicit targeting.
- Read shared config (e.g. `SLACK_WEBHOOK_URL`) from `~/.claude/.env`
  first, then `$(pwd)/.env`.

### `dev/EPICS/E*.md` / `dev/ROADMAP.md` format (local to each repo)

Every repo owns its own `dev/ROADMAP.md` and `dev/EPICS.md` — there is no
shared hub repo and no `ROADMAP_TARGET_REPO` config (T20261005-639913
retired that global variable; each file lives at the repo's own toplevel,
read and edited as plain local files). `/ipm` step 5b updates `dev/ROADMAP.md`
in place (creating it from `ipm/templates/ROADMAP.md` on first use);
`dev/EPICS.md` is human-authored, proposed/edited by `/retro` Phase 2b.

`ccxp/scripts/epic-status.sh` (T20260911-347027) reads the local
`dev/EPICS.md` to roll up epic-level progress into the daily `/ccxp` standup.
Per epic:

```markdown
### E1 — <title>
Goal: <one line — the standing goal this epic exists for>
Done when: <one line — the concrete completion condition>
Deadline: YYYY-MM-DD          # optional
- [T20260101-000001](../TODO/T20260101-000001-slug.md) — <title>   # link form
- T20260101-000002            # legacy plain form, still accepted
```

- One file per epic under `dev/EPICS/`; the legacy single `dev/EPICS.md` is still read when the directory is absent.
- Link paths are relative to `dev/EPICS/` and must follow the task file when it moves (close → `../JOURNAL/<date>-…`, park → `../PARKING/…`): `_taskid/epic-links.sh sync` does it, `lint` checks it.
- `/epic` (`epic/scripts/epic.sh`) is the operator surface over these files: `status` (read-only), `refresh` (sync + lint + propose missing members), `drive <E<n>>` (member tasks in epic-file order, one `/drive` each, failures summarized and skipped, final report by priority).

- No status rows in the file — status is always derived at standup time
  (from each task's own frontmatter + PR state), so the file can never drift
  out of sync with reality.
- `Deadline:` is optional; omit the line entirely when an epic has none.
- The bullet list is order-significant only for the "Leading" task tie-break
  (first-listed wins a rank tie) — otherwise unordered.
- This is the exact shape `tests/fixtures/epics/EPICS.md` exercises and
  `epic-status.sh`'s parser/render tests assert against — keep the two in
  sync rather than letting this doc drift from what the script actually
  parses.

## Shared helpers (`_<name>/`)

Helpers shared across skills live in leading-underscore directories at the
repo root (Claude Code only loads dirs containing `SKILL.md`, so these
stay invisible as skills). Current set:

- `_taskid/` — mint/resolve task IDs, blob-link URLs, orphaned-ref checks.
- `_gh/gh.sh` — `gh` wrapper that picks the authenticated account with
  access to the current repo. **Use this everywhere instead of bare
  `gh`.** On machines with multiple gh accounts, bare `gh` always uses the
  *active* account, which may not have access to the repo. The wrapper
  probes `gh auth status` accounts, prefers one with **write** access over
  a merely-readable one, and runs `gh` under it, scoped per-process via
  `GH_TOKEN` (no global mutation, no `gh auth switch`). Self-heals: if a
  cached pick still fails a write op with a permission-shaped error (e.g.
  "must be a collaborator"), it drops the cache entry and retries once
  with a different account (T20260911-140914).
  - **Opt-in Go build (T20261020-231370, experimental):** `bash _gh/go/build.sh`
    builds `_gh/bin/ccxp-gh`; with `CCXP_GH_GO=1` both wrappers exec it
    (account list from `gh auth status --json hosts`, no text parsing).
    Off by default; if the binary is missing the bash path runs.
- `_gh/git.sh` — same account-picking logic as `gh.sh`, for `git` commands
  that need GitHub auth over HTTPS (`push`, mainly). **Use this instead of
  a bare `git push`** on a multi-account machine — same rationale as
  `gh.sh`: don't hardcode `GH_TOKEN="$(gh auth token --user <name>)"` by
  hand, let the wrapper auto-detect the write-capable account
  (T20260911-140914). It also wires the repo's own **local** git config
  (`.git/config` only — never `~/.gitconfig`) on every invocation:
  `credential.helper` is pointed at `gh auth git-credential` and
  `url."https://github.com/".insteadOf` is set for both
  `git@github.com:` and `ssh://git@github.com/`, so a plain `git
  push`/`pull`/`fetch` also authenticates over HTTPS as the right account
  instead of depending on the SSH agent's currently-loaded key. This is
  self-contained and idempotent — no hook, no prior session required — so
  it works correctly even on a fresh clone that has never run anything
  else in this repo (T20260925-219021).
- `_session/` — on-main task claim lock, Project V2 board mirror,
  PR-ownership resolution, reclaim sweep for dead claims. See
  `_session/README.md`.
- `_ipm/` — current-iteration lookup and `scheduled:` stamping.
- `_journal/` — journal-move helpers for closing a task.
- `_docs/` — the shared markdown-lint wrapper (`lint-docs.sh`) and
  doc-impact/freshness checks.
- `_repos/` — repo registry and matcher behind `/repo` (`repos.sh scan|list|paths|resolve|switch|active`; `active.sh` is the active-repo pointer);
  user-specific paths live only in the user's config dir. See
  `_repos/README.md`.

## Notes

- Skills live at the repo root; `README.md` and `.git/` are ignored by
  Claude Code (only directories containing `SKILL.md` are loaded).
- There is intentionally no per-repo customization mechanism — this pool
  is a union and every machine gets all of it. Revisit if the pool grows
  past ~50 skills or you need per-project pinning.

## Migration notes

- `/ccxp-skills:update` was removed in the next release; use `/plugin`. The `ccxp-agent` persona refreshes automatically (`hooks/persona-check.sh`), so the `/agent-pairing update` subcommand was removed too (`/agent-pairing on|off|status` stay).
- The opt-in auto-update hook (`/update auto on|off|status`) was removed with it; use the marketplace auto-update toggle in `/plugin` or the `extraKnownMarketplaces.ccxp-skills.autoUpdate` settings key.
