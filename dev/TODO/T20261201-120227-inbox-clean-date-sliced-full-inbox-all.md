---
status: Open
estimation: 1
source: this conversation, 2026-12-01 (live run of /inbox-clean)
type: bug
description: inbox-clean sees only one 50-result page; slice by date and add --all
---

# T20261201-120227: inbox-clean date-sliced full-inbox coverage and --all

## Problem

- **Type**: bug
- Gmail connector `search_threads` returns at most 50 results per call (pageSize default 20) and never a `nextPageToken`, so token paging cannot work.
- `inbox-clean/SKILL.md` Read step (`in:inbox newer_than:<window>`, default 7d) sees one page, and the window also cuts older mail; a run on a 138-thread inbox processed 50.
- `resultCountEstimate` drifts between calls (93, 98, 89): approximate only, not an exact total.
- Done: Read step slices by date until every slice is under 50; `--all` covers the whole inbox; plan runs in batches of 50; report shows seen vs processed.

## Design

- **Owner's words**: "patch the skill" (after: "where is our limit on the /inbox-clean, how to extend it to cover all inbox emails?").
- Read: slice by `newer_than:`/`older_than:` (e.g. 4d, 4-10d, 10-30d, 30-90d, older); split any slice returning 50 until all return fewer; dedupe ids; compare summed count to the estimate (sanity only).
- `--all`: whole inbox via the slices; default stays 7d; `--window` still narrows.
- Plan: at most 50 threads per `inbox-clean.sh plan` call, one undo file per batch; skip threads already labeled `ccxp/archived` or `ccxp/needs-reply`.
- Report: total seen vs processed; list ids of threads whose sender could not be read.
