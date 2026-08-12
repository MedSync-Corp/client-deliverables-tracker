---
title: Deliverables Dashboard Build 7 - Divergence Fix Closing Report
tags: [medsync, deliverables-tracker, dashboard, build-7, closing-report, timezone, divergence]
project: medsync
status: shipped
date: 2026-08-12
type: report
summary: Three divergence mechanisms fixed in code. Zero database writes, proven by before/after checksums. US output byte-identical across 18,408 field comparisons per timezone; Kolkata now converges onto the US view.
---

# Build 7: Divergence Fix, Closing Report

Built on [[Deliverables-Dashboard-Build-7-Divergence-Fix-Prompt]], diagnosed in
[[2026-08-12-tracker-divergence-and-auth-discovery-report]] and
[[2026-08-12-tracker-live-readonly-findings]].

**No number was changed or adjusted. No UPDATE, INSERT, DELETE or UPSERT was issued
against production. No migration, no backfill, no repair script, no schema change.**
Every database statement in this session was a SELECT, and the Supabase MCP used was
configured with `--read-only`, which wraps every statement in a read-only transaction,
so a write was not reachable from this session even by mistake.

---

## Ship gate: all four pass

### Gate 1: zero delta against real production data

Old logic and new logic were run over the full production dataset for all 118 clients,
across 13 weeks (the current week, the 10 prior, and 2 ahead), comparing all nine
required fields plus three more.

| Timezone | Field comparisons | Deltas |
|---|---|---|
| America/New_York | 18,408 | **0** |
| America/Chicago | 18,408 | **0** |
| America/Denver | 18,408 | **0** |
| America/Los_Angeles | 18,408 | **0** |
| UTC | 18,408 | **0** |

Fields compared per client per week: `required`, `remaining`, `doneThis`, `carryIn`,
`targetThis`, `status`, `skipped`, `lifetime`, `weeksLeft`, plus `totalRemaining`,
`testDayN` and `started`. KPI totals (`totalReq`, `totalDone`, `totalRem`, row count)
were compared separately for each week, under both settings of the "Show started only"
filter. All matched.

Two details worth stating, because they are what make this a real proof rather than a
self-confirming one:

- The comparison runs against the **actual functions extracted from the edited
  `script.js`**, not a hand-copied reimplementation. `extract-live.mjs` brace-matches
  the real `toYMD`, `todayEST`, `mondayOf`, `pickBaselineForWeek`, `overrideForWeek`,
  `baseTargetFor`, `isStarted`, `sumCompleted`, `sumUTCs`, `rolloutProgress`,
  `startWeekDesc` and friends out of the shipped source and evaluates them.
- The fixture is a verified copy of production. 19 independent aggregates (row counts,
  quantity sums, min and max dates, active counts, the Sunday count) were computed from
  the fixture and from the database and compared. All 19 matched exactly, so no
  transcription error is hiding in the input.

### Gate 2: timezone convergence

The new logic produces **one identical output digest in every timezone tested**:

| Timezone | New-logic digest | Old-logic delta |
|---|---|---|
| America/New_York | `99c021350a3c9225` | 0 |
| America/Chicago | `99c021350a3c9225` | 0 |
| America/Denver | `99c021350a3c9225` | 0 |
| America/Los_Angeles | `99c021350a3c9225` | 0 |
| UTC | `99c021350a3c9225` | 0 |
| **Asia/Kolkata** | `99c021350a3c9225` | **550** |
| Europe/London | `99c021350a3c9225` | 550 |
| Asia/Manila | `99c021350a3c9225` | 550 |
| Australia/Sydney | `99c021350a3c9225` | 550 |

The before and after, stated as digests over the whole 13-week output:

- **Before:** US `518733e0d636c1d6`, Kolkata `2c505c7b5079e9d6`. Two different answers
  from the same database at the same instant.
- **After:** US `99c021350a3c9225`, Kolkata `99c021350a3c9225`. Identical.

The 550 old-versus-new deltas at positive UTC offsets are the bug being fixed. They also
prove the test is not passing vacuously: it detects the defect where the defect exists
and reports zero where it does not.

What Onkar was actually seeing on the current week (week of 2026-08-10), old value on
the left, corrected value on the right:

| Client | Field | Kolkata saw | Now sees (matches US) |
|---|---|---|---|
| DESERT | required | 2,765 | **1,478** |
| DESERT | carryIn | 1,383 | **96** |
| CPRC | required | 976 | **505** |
| CPRC | carryIn | 476 | **5** |
| MHSI | targetThis | 27 | **18** |
| WCRx | required | 0 | **30** |
| WCRx | status | green | **red** |

WCRx is the sharpest one: a client that showed nothing due and a green light on an
affected screen is actually carrying debt and is red.

Across all 13 weeks the corrections land as: `required` 146, `remaining` 99,
`targetThis` 98, `weeksLeft` 80, `carryIn` 46, `status` 45, `skipped` 36, plus 12 KPI
totals.

### Gate 3: zero writes, proven

Full-table checksums, `md5(string_agg(...))` over an ordered projection of every row,
taken before any code was touched and again after all work including verification:

| Table | Rows | Checksum before | Checksum after | Identical |
|---|---|---|---|---|
| clients | 118 | `b479811c34167fc0aef16544305c3ac3` | `b479811c34167fc0aef16544305c3ac3` | yes |
| completions | 1,364 | `f4347babcd5eec6480af918e68d1b554` | `f4347babcd5eec6480af918e68d1b554` | yes |
| weekly_commitments | 510 | `9f1a23829db5f5fd33ce53910a18713b` | `9f1a23829db5f5fd33ce53910a18713b` | yes |
| weekly_overrides | 135 | `5248ea16e3bc3304299d762cb28b026b` | `5248ea16e3bc3304299d762cb28b026b` | yes |
| rollout_plans | 9 | `c20bafdecb98d3ce0864d39f0c6767fd` | `c20bafdecb98d3ce0864d39f0c6767fd` | yes |
| rollout_weeks | 29 | `13aded5ab3329e53614286f0b166fe20` | `13aded5ab3329e53614286f0b166fe20` | yes |

Byte-identical on all six. Separately, the diff contains no added, removed or modified
`.insert(`, `.update(`, `.upsert(` or `.delete(` call anywhere. The only `delete` tokens
introduced are `URLSearchParams.delete`, which operate on the address bar.

### Gate 4: the 40 Sunday rows are untouched

| Metric | Before | After |
|---|---|---|
| Sunday-dated `weekly_overrides` rows | 40 | **40** |
| Of those, skip weeks (`weekly_qty = 0`) | 20 | **20** |
| Distinct clients affected | 20 | **20** |
| First occurrence | 2026-02-22 | 2026-02-22 |
| Most recent | 2026-08-09 | 2026-08-09 |

Unchanged. VITALITY's `start_week = 2050-03-30` and BDC's `0001-01-01` row are also
exactly as they were. Both are still visible in the data and both are still Braelee's
calls to make in the app.

---

## What shipped

### A. The date-key fix

All 12 sites where `.toISOString().slice(0,10)` was being used as a calendar-date key
now use the local-component helper `toYMD`:

| File | What it was |
|---|---|
| `script.js` | `overrideForWeek` lookup key (the critical one) |
| `script.js` | `currentWeekStr` in the baseline-change guard |
| `script.js` | `start_week` write on resume |
| `script.js` | client-detail override UI, including the `data-ovr` attribute that becomes the hidden form value |
| `script.js` | `ymd()` in the skip-week modal, feeding the radio values |
| `script.js` | `start_week` write on reactivate |
| `script.js` | `start_week` write on rollout-plan creation |
| `script.js` | recommendations modal day list |
| `reconcile.js` | both halves of the `dateTouchesLiveWeeks` guard window |

`reconcile.js` had no `toYMD` of its own, so it got a copy with a comment explaining why
`toISOString` must not be used for a date key.

The companion defect, comparing a date-only string parsed as UTC midnight against a
local-midnight `Date`, is fixed in `pickBaselineForWeek` and `isStarted` by comparing
normalised `YYYY-MM-DD` strings. Lexicographic order on that format is chronological
order, so the comparison is both correct and timezone-independent. The two sort sites
(the test-strip baseline lookup and the clients-list `latestQty`) now use a shared
`startWeekDesc` comparator. Those two were always order-consistent, since they compared
two UTC-parsed dates against each other rather than against a local one, so they are
normalisation rather than repair.

Left alone as instructed, and confirmed still present: `script.js` `confirmed_at` (a
genuine timestamp), the CSV export filename, and `import.html:371` (guarded by explicit
format regexes upstream).

### B. Per-browser UI state

- The week offset and the "Show started only" filter are now mirrored into the query
  string (`?week=-2&started=0`) and read back on load, so a link pasted into Slack
  reproduces the sender's screen. Clean state produces a clean URL: the parameters are
  removed rather than set when the values are at their defaults.
- `autocomplete="off"` added to the dashboard filter checkbox, the four recommendations
  scenario radios, the five recommendations capacity inputs, the clients page status
  filter, the five staffing capacity planner inputs, the reconcile month picker, and
  both `start_week` inputs. The staffing page's `setStaffCount` was deliberately left
  alone, since it is a real data-entry form rather than a view filter.
- The "(hiding N not-started)" hint now renders in **both** directions. Unchecking the
  box shows "(including N not-started)", so the broader number is never silent.
- `reconcile.html` no longer hardcodes `value="2026-07"`. The month defaults to the
  current New York month, set in `reconcile.js` on load. View default only: the write
  path is untouched and the live-week guard still runs on whatever is selected, and now
  also runs once on load rather than only on change.

### C. Staleness

- "Data as of HH:MM ET" now sits under the KPI row with a Refresh button. The stamp is
  rendered in New York time deliberately, so two people in different zones read the same
  clock rather than two different local ones.
- The page refetches when the tab becomes visible again after being hidden for more than
  three minutes.
- Deploy freshness uses a version marker, with one refinement worth flagging because it
  differs from the shape the prompt suggested. The prompt proposed a constant bundled at
  build time compared against a separately fetched marker. That is two files that can
  drift, and when they drift the failure is loud and permanent: every user gets a reload
  banner that never goes away. Instead **`version.js` is its own marker**. It is imported
  normally for the constant, and also re-fetched as text with `cache: 'no-store'` and
  regexed for the same literal. One file, one line to bump per deploy, and a false
  "reload" prompt is not reachable because the two values are physically the same
  characters. If someone forgets to bump it the banner simply never appears, which is
  exactly the behaviour before this file existed. It fails quiet, and it cannot move a
  number. Verified live in the browser: bundled and deployed both read
  `2026-08-12-build7`, and the banner correctly does not show.

**Deploy step, new:** bump `APP_VERSION` in `version.js` on every deploy.

### D. Query determinism

Every previously unpaginated select on the dashboard, clients, partners and client-detail
loaders now goes through `fetchAllRows` with a stable `.order('id')`, including the
`rollout_plans` selects, which were not on the list but feed an order-dependent `.find()`.

Before adding the ordering I checked that it cannot change a current result: there are
**zero** active commitments sharing a `client_fk` and `start_week`, and **zero** clients
with more than one active rollout plan. Those are the only places where return order
could decide a winner. Nothing is near the 1,000-row cap today, so this is preventive
and currently inert. Gate 1 confirms it moved nothing.

### E. Forward hygiene

Both `start_week` inputs now snap to a Monday, and **the direction is forward, not back.**
This is the one place where the obvious implementation would have quietly changed a
number, so it is worth being explicit.

`pickBaselineForWeek` matches with `start_week <= refMon`, which means a non-Monday value
already takes effect on the first Monday **on or after** it. Sunday 2026-08-09 already
behaves as the week of 2026-08-10. Friday 2026-08-14 already behaves as the week of
2026-08-17. Flooring to the containing week's Monday, which is what `mondayOf` does and
what I wrote first, would have pulled those baselines a week earlier and changed the
target. Ceiling to Monday instead writes down exactly what the picked date already meant.

Verified across eight cases including Sundays, mid-week days, and a year boundary: the
snapped value equals the pre-existing effective week in every one.

The 225 historical Sunday-dated `weekly_commitments` rows are untouched, as instructed.

---

## Report, do not fix

Three items observed and deliberately left alone.

**1. The `pickBaselineForWeek` comment was wrong, and the comment is what changed.**
It claimed "We don't filter by 'active' because we need historical baselines for past
weeks" while the code immediately did `r.active &&`. The comment now says plainly that
the function does filter by `active`, that past-week and carry-in math therefore uses
only currently-active baselines, and that this is deliberate here.

**The open question for you:** which of the two was the intent? Today, editing a client's
weekly target rewrites history, because the old baseline is deactivated and drops out of
every past week's math retroactively. If the comment described the intent, then the fix
is to keep inactive rows for past weeks, and that would change historical carry-in
numbers across the board. That is a real decision with real blast radius, not a typo.

**2. Dashboard and partners "Completed this week" will never reconcile.** The dashboard
figure counts only `status='active'` clients that pass the started filter. The partners
equivalent counts every client with a sales partner regardless of status. Both are
internally consistent and they measure different populations. Someone will eventually
raise it as a bug. Unchanged.

**3. `staffing.js` has two date defects.** `staffing.js:148` builds its 30-day series
with `Date.now() - i * 86400000`, which duplicates or skips a calendar day at each DST
transition, and `staffing.js:206` takes `slice(-7)` as "last 7 days" including weekends.
Unchanged.

**4. `staffing.js:105`, flagged as asked.** It sends a full ISO timestamp into
`.gte('occurred_on', ...)` against a DATE column. I checked the actual comparison
semantics against the live database rather than assuming them. Postgres promotes the DATE
to a timestamp at midnight, so the comparison is `2026-06-13 00:00:00 >= 2026-06-13
21:34:00`, which is **false**. Confirmed by query:

```sql
SELECT DATE '2026-06-13' >= '2026-06-13T21:34:00Z'::timestamptz;  -- false
SELECT DATE '2026-06-14' >= '2026-06-13T21:34:00Z'::timestamptz;  -- true
```

So the oldest day of the requested window is silently **dropped**, and which day that is
drifts with the wall-clock time the page happens to be loaded.

This is currently harmless, and the reason is worth writing down: `fetchData(60)` pulls a
60-day window while `buildDailySeriesEST(..., 30)` only ever displays 30 days. The dropped
day is always 30 days older than anything that reaches the chart or the table, so no SPH
number moves today. It becomes a real defect the moment the fetch window and the display
window are brought closer together.

Not touched, because changing it could move a staffing number and that is outside this
build. Worth a one-line fix in a staffing build: pass `toYMD(since)` instead of
`since.toISOString()`.

---

## Sync contract

Confirmed against [[Deliverables-Tracker-Sync-Contract]]. This build is read-side and
code-only, and the contract is untouched:

- All ten selected `clients` columns are still present with their current types:
  `name`, `acronym`, `sales_partner`, `completed`, `total_lives`, `reported_lives`,
  `paused`, `pause_reason`, `first_roster_date`, `ehr_access`. No select column list was
  narrowed.
- `completions.id` is untouched. No re-keying, no writes at all.
- `weekly_commitments.active` is still written as a literal boolean `true` / `false` at
  all four write sites. No write site was modified.
- No `acronym` value was changed. No schema change of any kind.
- The status dual-write path (`setClientStatus`) was not modified.

---

## Verification I could not do

I could not sign in to the deployed app, so I have **not** visually confirmed the
rendered dashboard against a logged-in session. What I did verify in a browser: the full
module graph loads with zero console errors, including the two new files, the page
correctly redirects to login when unauthenticated, the version marker self-comparison
returns matching values and suppresses the banner, and the Monday-snap arithmetic is
correct.

The numbers themselves are verified far more strongly than a screenshot would manage,
by 18,408 field comparisons per timezone against real production data using the shipped
functions. But the visual check of the new "Data as of" row and the shared-link
behaviour is worth thirty seconds from someone who can log in.

Suggested check once deployed: open the dashboard, confirm "Data as of HH:MM ET" and the
Refresh button appear under the KPIs, navigate back two weeks, uncheck "Show started
only", copy the URL, and open it in another browser. It should land on the same week with
the same filter and show "(including N not-started)".

---

## Files changed

| File | Change |
|---|---|
| `script.js` | date-key fix, string date comparisons, URL view state, Monday snap, freshness wiring, pagination and ordering, hint in both directions |
| `reconcile.js` | `toYMD` helper, guard window fix, month picker defaults to current month |
| `index.html` | freshness row under KPIs, `autocomplete="off"` on filter and scenario radios |
| `clients.html` | `autocomplete="off"` on status filter, Monday-snap on `start_week` |
| `client-detail.html` | Monday-snap on `start_week` |
| `staffing.html` | `autocomplete="off"` on the five capacity planner inputs |
| `reconcile.html` | month picker no longer hardcoded to 2026-07 |
| `version.js` | new, deploy marker plus self-comparison |
| `freshness.js` | new, data-as-of stamp, refresh, visibility refetch, reload banner |

The proof harness and the production fixture are deliberately **not committed**. The
fixture contains real client names and production volumes, and the repository is
reachable publicly. Both live in the session scratchpad.

---

## Still open, carried forward

- The four disagreeing Sunday-row collisions from the findings report (AZORTHO 500 vs 3,
  QUANTUM 30 vs 8, SITTO twice) still need Braelee's decision. Build 7 changed nothing
  about them, and now that new writes land on Monday the set is closed rather than
  growing.
- VITALITY's `2050-03-30` baseline still makes that active client invisible on the
  dashboard for everyone. One edit in the app fixes it whenever you want it fixed.
- The `pickBaselineForWeek` active-filter question above.
- Build 8 (RLS and roles) and Build 9 (accounts) are unaffected by this build.

*This report needs filing to the vault.*
