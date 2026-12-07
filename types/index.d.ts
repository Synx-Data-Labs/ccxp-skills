// Types and $.state contract of the ccxp-hud mod (hud/register.tsx). The
// contract must be self-contained, so the shared shapes are defined here and the
// module's files import them from '../types'.

export type Field = 'repo' | 'branch' | 'task' | 'ap' | 'ctx' | 'jobs' | 'ci' | 'rate' | 'lastat' | 'ver' | 'queue' | 'nightly' | 'issues' | 'bus'

/** Which CI run the band shows; unset (undefined) means no CI segment. */
export type CiConfig = {
  /** Workflow file name (e.g. `nightly.yml`) or numeric id. Required. */
  workflow: string
  /** Branch to look at; undefined means the repo's default branch. */
  branch?: string
  /** `owner/repo`; undefined means the current repo. */
  repo?: string
  /** `false` hides the ETA on a running run; undefined (the default) shows it. */
  eta?: boolean
}

/** Where the queue cell reads dev/TODO from: the repo's default branch on origin (default; git object reads, no checkout) or this clone's working tree (opt-in). */
export type QueueSource = 'working-tree' | 'default-branch'

export type QueueConfig = {
  source: QueueSource
}

/** Customer-issue stats cell source (opt-in): the GitHub issues of `repo` (`owner/name`); `ghConfigDir` is the gh config dir (account) to read them with. */
export type IssuesConfig = {
  repo: string
  ghConfigDir?: string
}

export type HudConfig = {
  enabled: boolean
  userMessage: boolean
  band: boolean
  userBorder: string
  userColor: string
  fields: Field[]
  pollSeconds: number
  ctxWarn: number
  ctxCrit: number
  /** Fill band colour: a name (gray, blue, green, yellow, purple) or `#rrggbb`; default gray. The fill itself is always on. */
  fillColor: string
  /** Show the ccxp-skills version segment (`ccxp 5.0.0`, plus `→ 5.1.0` when newer is released); default true. */
  version: boolean
  /** CI segment source; undefined (the default) hides the segment. */
  ci?: CiConfig
  /** Queue cell source; undefined means `{ source: 'default-branch' }`. A project file's value replaces the user file's. */
  queue?: QueueConfig
  /** Customer-issue stats cell; undefined (the default) hides the cell and runs no lookup. */
  issues?: IssuesConfig
  /** Weekly trend row (queue, support, autopilot; see "Trend band" in hud/README.md); undefined means on, `false` hides it and stops the lookup. */
  trend?: boolean
}

/** Rolling-24h and lifetime autopilot progress (`autopilot-state.sh stats`); absent when there is nothing to show. */
export type ApStats = {
  /** The history log has at least one entry. */
  has_history: boolean
  /** merged_24h/cycles_24h are an estimate from the state's calendar-day counters (the log does not cover the whole window; can be too high or too low); false = exact. No trend arrow is drawn for an estimate. */
  approx: boolean
  merged_24h: number
  cycles_24h: number
  /** Lifetime merged tasks per 24 h. */
  avg_merged_24h: number
  /** merged_24h against the average at one decimal: up = better (green arrow), down = slower (red arrow), flat = same (no arrow). */
  trend: 'up' | 'down' | 'flat'
}

/** The autopilot's EFFECTIVE parallelism settings (`autopilot-state.sh config-show --json`); the HUD never re-derives defaults or clamps. */
export type ApConfig = {
  /** Cycles allowed at the same time. */
  max_dop: number
  /** Slots kept back from routine picks; null until the autopilot knows the key (then max_dop is shown alone). */
  reserved_slots: number | null
  /** `override` (set in dev/.autopilot-config.json) or `default`. */
  source: 'override' | 'default'
  /** dev/.autopilot-config.json exists. */
  file: boolean
}

export type Autopilot = {
  status: string
  prefix: string
  elapsed_hr: number
  requested_hr: number
  stuck: number
  cycle: number
  last_outcome: string
  last_task: string
  stuck_reason: string
  stop_reason: string
  /** Tasks merged this run; 0 for state files written before the field existed. */
  merged: number
  /** Epoch seconds of the next loop wake (`next_wake_at`); 0 when absent or unparseable. */
  next_wake_at: number
  /** A cycle is running (`busy_since` set and under 3 h old). */
  busy: boolean
  /** Task id the running cycle drives (`current_task`); "" when idle or not recorded. */
  current_task: string
  /** Parallel cycles running (`max_dop` > 1); 0 when none, 1 for a single cycle. */
  busy_slots: number
  /** Of busy_slots, the cycles in routine slots (not marked urgent); they alone count against the routine limit. */
  busy_routine: number
  stats: ApStats | null
}

/** Jobs started in the rolling last 24 h against the lifetime average per day (`ledger.sh stats`); absent when the ledger has never counted a job. */
export type JobStats = {
  /** jobs_24h may be too low (the start log does not cover the whole window yet); false = exact. No trend arrow is drawn for it. */
  approx: boolean
  /** The average rests on an estimated first-job time (the log was seeded from the lifetime counter). */
  avg_approx: boolean
  jobs_24h: number
  /** Lifetime jobs per day. */
  avg_jobs_day: number
  /** jobs_24h against the average at one decimal: up = busier (green arrow), down = quieter (red arrow), flat = same (no arrow). */
  trend: 'up' | 'down' | 'flat'
}

export type Ledger = {
  running: { job: number; title: string; flags: string }[]
  lifetime_jobs: number
  stats: JobStats | null
  /** Parked items; the HUD shows only the count (length). */
  parked: { id: string }[]
  /** Thread counts by state (ledger schema 4 `threads`; closed ones are not counted). Zeros on a v3 ledger; absent on older helpers. */
  threads?: { waiting: number; open: number; parked: number }
  next_job: number
  updated_at: string
}

/**
 * Breakdown of dev/TODO/queue.md; every task is in exactly one of ready|blocked|epic|claimed, so those sum to `total`.
 * `blocked` = `Blocked by T<id>` while that task is still open.
 */
export type Queue = {
  total: number
  ready: number
  blocked: number
  epic: number
  /** Held by another session; shown only when above 0. */
  claimed: number
  /** Autopilot holds (keys of the state file's `.holds`); shown in the AUTOPILOT section as `2 held by autopilot` only when above 0. Absent in an older helper answer = 0. */
  apholds?: number
  /** Set when the queue was read from origin/<branch> (queue.source `default-branch`): the cell then reads `queue@<branch>`. */
  branch?: string
  /** `default-branch` was asked for but origin/<default> was unavailable, so the working tree was read; the cell reads `queue@wt`. */
  fallback?: boolean
}

/** The largest count seen over the last 180 days, the last 30 days and the last 7 days (nested windows; the issues cell). */
export type QueueHwm = { d180: number; d30: number; d7: number }

/** Customer-issue stats (hud-issues.sh): open issues, the open ones not yet delivered, and the max open over 180 / 30 / 7 days. */
export type Issues = {
  open: number
  /** Open issues without the delivered status label; never above `open`. */
  undelivered: number
  /** Absent when unknown; always d180 >= d30 >= d7 >= open. */
  hwm?: QueueHwm
}

/** SynxDB nightly (hud-nightly.sh): red and green days in the last 30 UTC days, and the last 7 days as a strip. */
export type Nightly = {
  /** Days in the last 30 on which some nightly run failed or timed out. */
  red: number
  /** Days in the last 30 on which every counted nightly run succeeded; absent in a cache written before the green count existed. */
  green?: number
  /** Last 7 UTC days, oldest to newest: `+` green day (every run succeeded), `-` red day, `.` no completed run. */
  strip: string
}

/** One weekly-trend line (hud-trend.sh): `short` for the band, `full` for details. Only the helper's text is ever drawn. */
export type TrendRow = { key: 'queue' | 'support' | 'ap'; label: string; short: string; full: string }
export type Trend = { rows: TrendRow[] }

export type CiState = 'passing' | 'failing' | 'running' | 'unknown'

export type Ci = {
  state: CiState
  /** Epoch seconds the last run was created, 0 when unknown. */
  at: number
  /** Failing only: the failed run's page (`https://github.com/<owner>/<repo>/actions/runs/<id>`), to drill down by hand. */
  url?: string
  /** Only while the newest run is in progress and the helper had >= 3 completed runs to learn from (seconds / epoch seconds). */
  eta?: CiEta
}

/** Typical duration of the workflow's recent successful runs (see `hud/scripts/hud-ci.sh`). */
export type CiEta = { start: number; typ: number; min: number; max: number; n: number }

/** The ccxp-skills plugin version segment; `latest` is set only when strictly newer than `installed`. */
export type PluginVersion = {
  installed: string
  latest: string | null
  /** The plugin's GitHub repo URL from its plugin.json (`https://github.com/<owner>/<repo>`); absent when unknown. */
  url?: string
  /** Commits on the default branch after the installed version's release tag (hud-version.sh); absent when none, unknown or offline. */
  unreleased?: { count: number }
}

/** Unread notes on the cross-account bus (hud-bus.sh, from `bus.sh status --json`): how many and who sent the newest. */
/**
 * The cross-account bus (hud-bus.sh, `_bus/bus.sh info --json`). Only `unread` and `from` are guaranteed (an older helper sends
 * just those, and only while notes are unread); the rest is present when the profile is set up. Counts and names, never note text.
 */
export type Bus = {
  unread: number
  from: string
  /** This session's agent name; absent on an older helper. */
  name?: string
  label?: string
  /** Profile folder's base name. */
  profile?: string
  /** me = this session holds the name; other = another profile holds it; live = a registered session whose id differs (this one after /clear, or a second session); none = no live holder; unknown = no session id. */
  owner?: 'me' | 'other' | 'live' | 'none' | 'unknown'
  /** Another profile is registered under the same name (`send --to <name>` is ambiguous); null when not known. */
  clash?: boolean | null
  sent?: number
  received?: number
  /** Retention window the counts cover, in days. */
  window_days?: number
  /** The counts may be low: a mailbox file hit the read cap. */
  truncated?: boolean
  /** Other registered agents and when each was last seen (epoch seconds, 0 = unknown). */
  others?: Array<{ name: string; seen: number }>
}

/** How far the branch is from its remote (hud-behind.sh); absent data (0 behind and 0 ahead, detached, no reference) is null on the helper. */
export type Behind = { behind: number; ahead: number; base: 'upstream' | 'origin' }

export type HelperData = {
  /** Repository name (origin's last path part, else the folder name); always present. */
  repo: string
  task_id: string
  task_title: string
  branch: string
  worktree: string
  /** The session cwd the helper ran for ('' when unknown). */
  cwd: string
  /** owner/name (or the main worktree's folder name when there is no remote); null outside a git repo. */
  repo_slug: string | null
  /** Working-tree root of `cwd`; null outside a git repo. */
  repo_root: string | null
  /** Short commit id when HEAD is detached, else ''. */
  head: string
  /** Changed tracked files (capped at 99); null when unknown or not a repo. */
  dirty: number | null
  /** gh account of the directory (direnv GH_CONFIG_DIR + hosts.yml, never the token); null when unknown. */
  gh_account: string | null
  /** Commits behind and ahead of the upstream (or origin's default branch); null when level, detached or unknown. */
  behind: Behind | null
  autopilot: Autopilot | null
  /** The autopilot's effective max_dop and reserved slots; null unless the autopilot is on/paused or a config file exists. */
  ap_config: ApConfig | null
  /** Job ledger (hud/scripts/ledger.sh), null when there is none. */
  ledger: Ledger | null
  /** dev/TODO/queue.md breakdown; null when the repo has no queue. */
  queue: Queue | null
  /** Last run of the configured CI workflow (cached by the helper), null when unconfigured or unknown. */
  ci: Ci | null
  /** Nightly last-7-days strip and 30-day green and red day counts (cached by the helper), null when unknown. */
  nightly: Nightly | null
  /** Customer-issue stats; null when not configured or unknown. */
  issues: Issues | null
  /** Weekly trend lines (cached by the helper); null or absent when off or unknown. */
  trend?: Trend | null
  /** Unread cross-account bus notes; null when the bus is off for this profile or nothing is unread. */
  bus: Bus | null
  /** Installed ccxp-skills version and the newer released one (hud-version.sh), null when off or unknown. */
  plugin: PluginVersion | null
  /** Epoch seconds of the session's last submitted prompt, 0 when unknown. */
  last_input_at: number
}

export type Jobs = { running: number; waiting: number; failed: number }

export type Snapshot = {
  helper: HelperData | null
  /** Context left, 0-100, or null before the first reading. */
  ctxLeft: number | null
  rateUsed: number | null
  /** Epoch seconds when the 5-hour window resets, or null when the engine does not say. */
  rateResetsAt: number | null
  /** 7-day window: percent used and reset epoch seconds (null when the engine reports no such window). */
  rate7Used: number | null
  rate7ResetsAt: number | null
  jobs: Jobs
  /** True when the last helper run failed: the helper part is the previous one. */
  stale: boolean
  /** True for a couple of refreshes after the working repo changed (a `/cd`, or a shell cd). */
  moved: boolean
  /** `$.session.root()` at the last refresh (null when unreadable); the band shows `(root: X)` only when the cwd is outside it. */
  sessionRoot: string | null
}

declare module 'claude-code' {
  interface PluginState {
    'ccxp-skills': { snapshot: Snapshot; config: HudConfig; details: boolean }
  }
}
