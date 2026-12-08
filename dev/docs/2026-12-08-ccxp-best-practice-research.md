# ccxp best-practice research (2026-12-08)

Task: T20261207-306853. All sources accessed 2026-12-08. Evidence level per claim: **V** = page read, **S** = search summary only, **U** = unverified. Features marked "preview" or "experimental" may change.

## Bottom line

- Claude Code now ships built-ins for the dispatcher, job and HUD parts of ccxp: `claude --agent`, `claude --bg`, `claude agents --json`, hooks, scheduled tasks and channels. ccxp should stop keeping its own copy of any state or mechanism a built-in covers, once a spike confirms the built-in (several are previews or were read as search summaries only).
- What stays ccxp-specific: the task queue with claims and merge gates (`/drive`, `/address-pr`), the decisions log, and CI auto-RCA. No off-the-shelf tool covers the whole loop; the field matches pieces only.
- Direction for the owner's KISS goal: fewer concepts, by replacing four (job ledger state, HUD state, routines wake, bus transport) after a spike each, and by moving persona prose into hooks.

## Sources by area

### Claude Code built-ins

- Subagents: own context, `background: true`, `isolation: worktree`, `memory:`; `claude --agent <name>` pins a persona as the main session (V) <https://code.claude.com/docs/en/sub-agents>
- Background sessions: `claude --bg`, `claude agents` dashboard, `claude agents --json` is the supported state read (do not parse `~/.claude/jobs/`), `Notification` hook types `agent_needs_input` / `agent_completed`; research preview (V) <https://code.claude.com/docs/en/agent-view>
- Parallelism options compared: subagents, agent view, agent teams, `/batch`, `/fork`, cross-session messaging (V) <https://code.claude.com/docs/en/agents>
- Agent teams: shared task list and messaging; experimental, off by default (S) <https://code.claude.com/docs/en/agent-teams>
- Hooks: `SessionStart` can inject `additionalContext`; `PreToolUse` allow/deny/ask; `Notification`, `TaskCompleted`, `Stop` (V, first 100k characters) <https://code.claude.com/docs/en/hooks>
- Memory: CLAUDE.md target under 200 lines; auto-memory loads the first 200 lines or 25 KB; `.claude/rules/` scopes by path (V in part) <https://code.claude.com/docs/en/memory>
- Permission modes and auto mode: deny rules apply in every mode; a classifier gates tool calls (S) <https://code.claude.com/docs/en/permission-modes>, <https://code.claude.com/docs/en/auto-mode>
- Scheduled tasks: cloud routines, desktop tasks, session-scoped `/loop`; preview (S) <https://code.claude.com/docs/en/routines>, <https://code.claude.com/docs/en/scheduled-tasks>
- Channels: MCP server pushes events into a running session, two-way, allowlisted senders; preview (V) <https://code.claude.com/docs/en/channels>
- GitHub Actions: `@claude` and automation mode on any event incl. cron; bot actors need `allowed_bots`; commits from `GITHUB_TOKEN` do not trigger CI (V) <https://code.claude.com/docs/en/github-actions>

### Other agent tools and frameworks

- LangChain Deep Agents async subagents: supervisor returns a task id at once; `start/check/update/cancel/list_async_task`; the closest public match to the ccxp dispatcher plus ledger (S) <https://docs.langchain.com/oss/python/deepagents/async-subagents>
- GitHub Copilot coding agent and Agent HQ: issue-assigned agent opens a PR; workflows need a human click; the agent cannot approve or merge; one extra approval required when the repo requires one (V in part) <https://docs.github.com/en/copilot/how-tos/use-copilot-agents/coding-agent/review-copilot-prs>, <https://docs.github.com/en/copilot/concepts/agents/coding-agent/agent-management>
- Cursor Cloud Agents with Automations (schedule or event triggers) (S) <https://cursor.com/docs/cloud-agents>
- OpenAI Codex: subagents, cloud containers, Automations, AGENTS.md (S) <https://developers.openai.com/codex/subagents>
- Microsoft Agent Framework 1.0 (successor of AutoGen); LangGraph checkpointed graphs (S/U) <https://devblogs.microsoft.com/agent-framework/microsoft-agent-framework-version-1-0/>
- Devin, Jules, Aider, OpenHands, CrewAI: not verified; not cited.

### Task queues, claims, specs

- Beads: git-backed dependency-graph tracker, `bd ready`, work leases (S) <https://github.com/steveyegge/beads>
- Kiro specs: requirements, design and tasks files, task waves, status marks (V) <https://kiro.dev/docs/specs/>
- Taskmaster: one JSON store, never hand-edited, MCP tools write it (V) <https://unpkg.com/task-master-ai@0.43.0/dist/assets/AGENTS.md>
- spec-kit: spec-driven tasks.md; community checks that done tasks have code (V) <https://raw.githubusercontent.com/github/spec-kit/HEAD/AGENTS.md>
- Worktrees per agent (`--worktree`, `.claude/worktrees/`); no standard claim or lock protocol found; lease or timeout is the common ask (V in part) <https://code.claude.com/docs/en/worktrees>

### Memory and decisions

- Letta: always-loaded core blocks plus on-demand archival memory (V) <https://docs.letta.com/guides/agents/architectures/memgpt>
- Mem0: external vector/graph store with add and search; vendor comparisons conflict (S) <https://mem0.ai/compare/mem0-vs-letta>
- ADRs and memory MCP servers: not researched (U).

### CI repair, schedules, cadence, messaging

- GitHub Agentic Workflows "CI Doctor": `workflow_run` failure trigger, read-only diagnosis, technical preview (V/S) <https://github.github.com/gh-aw/gallery/ci-failure-investigation/>
- Cautions: cost grows if AI runs on every failure; limit to one or two failure types and require evidence (S) <https://dev.to/bgener/github-agentic-workflows-building-self-healing-ci-for-net-5f7f>
- Sentry Seer (RCA, then fix, then PR, actionability gate) and Datadog Bits AI SRE (S) <https://docs.sentry.io/product/ai-in-sentry/seer/autofix>
- Scrum.org on agent teams: review human-rejected agent PRs at retro, track a deviation rate, run an agent before the retro to gather data (S) <https://www.scrum.org/resources/blog/how-do-sprint-retrospective-when-half-your-team-ai-agents>
- Claude in Slack routes `@Claude` coding requests to Claude Code on the web (S) <https://code.claude.com/docs/en/slack.md>
- A2A protocol (Linux Foundation, 1.0): networked agent-to-agent calls, heavier than a same-machine bus (S) <https://github.com/a2aproject>
- Community write-up of the agent-teams mailbox (file inboxes with locks): reverse-engineered, may change (S) <https://dev.to/nwyin/reverse-engineering-claude-code-agent-teams-architecture-and-protocol-o49>

## Keep, simplify, replace, drop

| ccxp concept | What others do | Verdict | Reason and next step |
|---|---|---|---|
| Dispatcher persona (`ccxp-agent`) | `claude --agent` pins a delegating persona; Deep Agents supervisor returns task ids at once | **Simplify** | The idea is standard; shrink the text (E2) and move reactive rules to hooks. Follow-up T20261207-299714 |
| Background subagents and `claude --bg` launch | Built-in `--bg`, `--name`, `--agent`, daemon, agent view | **Replace if the spike confirms** the launcher glue (`job-launch.sh`, `job-status.sh`) where native flags suffice | Spike in T20261207-406741 |
| Job ledger (rows, state) | `claude agents --json` is the supported state read | **Replace if the spike confirms** job state; **keep** only owner-facing fields the built-in lacks (task id, thread) | T20261207-406741 |
| Threads (owner-facing topic with one open question) | Copilot Agent HQ, Deep Agents task records have no owner-question concept | **Simplify** | Fold into the ledger row once state is native; decide in T20261207-406741 |
| HUD | Agent view dashboard and footer count | **Replace if the spike confirms** the job cells; **keep** ccxp-specific cells (KPI, bus) | T20261207-406741 |
| Context briefings per job | `SessionStart` `additionalContext`, `--agent`, subagent `memory:` | **Simplify** | Inject through a hook instead of a hand-built file path | T20261207-299714 |
| Decisions log (`d<n>`) | ADRs (U), CLAUDE.md and `.claude/rules/`, Letta archival tier | **Keep**, shrink | Only cross-task rules stay; task-scoped ones live in the task design. Already E4 |
| Terms glossary | Same layers as rules | **Keep** as is | Already one lookup in layers; no third list |
| Memory | Auto-memory, 200-line cap | **Keep** built-in only | No ccxp copy; never a rule source |
| `/drive` + `/autopilot` task loop | Copilot agent (issue to PR), Kiro specs, Taskmaster, Beads; no full-loop match | **Keep** | The queue, design-score gate and anti-steal claims have no off-the-shelf equal |
| Claims | Beads leases; worktree per agent; no standard | **Keep**, add lease expiry check | Claim reclaim sweep exists; verify it covers a dead session. Minor, rolled into the consent task below |
| Merge gates and `/address-pr` | Copilot: requester cannot approve; extra approval; human click for workflows | **Keep** | Already stricter than the field; same principle |
| Consent and authorization list | Permission modes; deny-always rules; auto-mode classifier | **Simplify** | Express standing allow/deny as Claude Code permission rules where possible. T20261207-304946 |
| Routines (standup, IPM, retro, nightly, support) | Cloud routines, desktop scheduled tasks, Cursor Automations, Actions cron | **Replace if the spike confirms** the wake-driven scheduler; **keep** the routine content | T20261207-321460 |
| Retro | Scrum.org: human-rejected PR review, deviation rate | **Keep**, add two measures | T20261207-156817 |
| Cross-profile bus | Channels (push into live session), cross-session messaging, A2A (too heavy) | **Replace if the spike confirms** the transport: channels or cross-session messaging cover one-machine, two-profile use | Spike in T20261207-281855 |
| CI-failure auto-RCA | gh-aw CI Doctor, Sentry Seer; read-only diagnosis, gate on actionability, cost caps | **Keep**, add scope and cost caps and an evidence rule | T20261207-514966 |
| Slack alert handling | Claude in Slack: an `@Claude` mention routes coding work to Claude Code on the web (S, see sources) | **Keep** | Same shape as ours; revisit if Claude in Slack covers alert threads |

## Recommendations, ranked

- 1. Spike replacing job state with `claude agents --json` (ledger and HUD job cells). Removes the most custom state; the API is the supported read. Epic E2. Task T20261207-406741.
- 2. Move reactive persona rules to hooks (`SessionStart` briefing and resume, `Notification` for finished and blocked jobs). Cuts persona bytes without losing behaviour. Epic E2. Task T20261207-299714.
- 3. Spike cloud or desktop scheduled tasks as the routine wake. Task T20261207-321460.
- 4. Spike channels or cross-session messaging for the bus. Task T20261207-281855.
- 5. Express standing consent as native permission rules where they fit. Epic E4 (decisions to code). Task T20261207-304946.
- 6. Cap and gate CI auto-RCA. Task T20261207-514966.
- 7. Add the two retro measures. Task T20261207-156817.

## Rejected or not pursued

- A2A and Mem0: heavier than needed for a one-machine, one-owner workflow.
- Beads or Taskmaster as the queue: the markdown task files plus claims already work and are reviewed through PRs; a database store would add a concept.
- Agent teams: experimental and off by default (S); one source says teammates are not worktree-isolated (S, unconfirmed).

## Caveats

- Most vendor pages for scheduled tasks, auto mode, Codex, Cursor and Copilot agent management were read as search summaries only; confirm on the primary page before building on any of them.
- Several Claude Code features are research previews; each follow-up must check the current docs first.
- Devin, Jules, Aider, OpenHands, CrewAI, PagerDuty and Dependabot/Renovate were not verified and are not covered by this report.
