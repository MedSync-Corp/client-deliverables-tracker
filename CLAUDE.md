# CLAUDE.md - AI Assistant Reference Guide

## Project Overview

**Client Deliverables Tracker** - Internal web app for tracking healthcare client onboarding deliverables. Tracks completion counts, weekly targets, and pace status for medical summary processing (RECAPs).

**Key Constraint**: HIPAA-compliant - stores only counts/dates, NO PHI (Protected Health Information).

**Users**: Internal operations team managing client deliverables.

---

## Tech Stack

| Technology | Purpose |
|------------|---------|
| Vanilla JavaScript (ES6+) | Application logic |
| Web Components | Reusable UI elements |
| Tailwind CSS (CDN) | Styling |
| Chart.js 4.4.4 (CDN) | Data visualization (staffing page only since Build 4) |
| Supabase | PostgreSQL backend + Auth |

**No build step** - pure static files served directly.

---

## File Structure

```
├── index.html          # Dashboard - KPIs, attention chips, test strip, due this week (no charts since Build 3)
├── clients.html        # Client list with CRUD operations (header links to reconcile.html)
├── reconcile.html      # Bulk production reconciliation (Build 6) — true lifetime totals
├── reconcile.js        # Standalone module for reconcile.html (~380 lines)
├── client-detail.html  # Single client view: Edit details, Change-status dropdown,
│                       # rollout card, weekly targets, danger-zone delete, masked EMR creds
├── staffing.html       # SPH metrics, capacity planner
├── partners.html       # Sales partner grouping view
├── login.html          # Authentication
│
├── script.js           # Main logic (dashboard, clients, partners) ~1800 lines
├── staffing.js         # SPH calculations, capacity planning ~420 lines
├── auth.js             # Authentication (signIn, signOut, requireAuth)
├── supabaseClient.js   # Singleton Supabase client
├── env.js              # Credentials (SUPABASE_URL, SUPABASE_ANON_KEY) [gitignored]
│
├── version.js          # Deploy marker (APP_VERSION) + self-comparison — BUMP ON EVERY DEPLOY
├── freshness.js        # "Data as of" stamp, Refresh, refetch on tab return, reload banner (Build 7)
│
├── navbar.js           # <app-navbar> component
├── kpi-card.js         # <kpi-card> component
├── status-badge.js     # <status-badge> component (R/Y/G)
├── footer.js           # <app-footer> component
├── log-modal.js        # <log-modal> component (completion logging form)
├── toast.js            # Toast notification system
│
├── style.css           # Minimal custom CSS (Tailwind handles most)
└── .gitignore          # Ignores .claude/, env.js, OS files
```

---

## Database Schema (Supabase/PostgreSQL)

### clients
```sql
id UUID PK, name TEXT, acronym TEXT, total_lives INT,
reported_lives INT, first_roster_date DATE, ehr_access BOOL,
contact_name TEXT, contact_email TEXT, instructions TEXT,
sales_partner TEXT,
status TEXT CHECK (active|paused_client|paused_medsync|awaiting_patients|term|contract_complete),
is_test BOOL,
completed BOOL, paused BOOL, pause_reason TEXT  -- LEGACY, kept in sync (see below)
```
*`total_lives` = RECAP-eligible population. `reported_lives` = total patient population reported by client. `first_roster_date` = when first roster was received. `ehr_access` = whether EHR access has been granted.*

**Status model (since 2026-07-01):** `status` is the source of truth. "Not Started" is derived (status `active` with no active commitment) and never stored. The legacy booleans `completed`/`paused`/`pause_reason` are **dual-written** on every status change because the COO Dashboard CRM cron (service_role) reads them by column name — never write one without the other. All status writes go through `setClientStatus()` in script.js. `is_test` flags test clients (used by the dashboard test/active split).

### weekly_commitments
```sql
id UUID PK, client_fk UUID FK, weekly_qty INT,
start_week DATE, active BOOL
```
*Baseline weekly target. `active=true` is current commitment.*

### weekly_overrides
```sql
id UUID PK, client_fk UUID FK, week_start DATE,
weekly_qty INT, note TEXT
```
*Per-week target overrides (takes precedence over baseline).*

### completions
```sql
id UUID PK, client_fk UUID FK, occurred_on DATE,
qty_completed INT, qty_utc INT, note TEXT
```
*`qty_utc` = Unable To Complete count.*

### staffing_snapshots
```sql
id UUID PK, effective_date DATE, staff_count INT, note TEXT
```
*Staff headcount history for SPH calculations.*

### rollout_plans (since Build 2, 2026-07-01)
```sql
id UUID PK, client_fk UUID FK, total_population INT, test_files_qty INT (default 5),
weeks_planned INT (default 3), weekly_qty INT,
status TEXT CHECK (active|completed|canceled), note TEXT, created_at TIMESTAMPTZ
```
*Mass-roster delivery plans. `weekly_qty = ceil((total_population - test_files_qty) / weeks_planned)`, stored at creation. One active plan per client (partial unique index). Creating a plan also writes a new baseline `weekly_commitments` row (current-week Monday start) and clears `is_test` — that is the ONLY time a plan touches target math.*

### rollout_weeks
```sql
id UUID PK, plan_fk UUID FK (CASCADE), week_index INT (ORDINAL 1-based, NOT calendar-anchored),
qty INT, confirmed BOOL, confirmed_at TIMESTAMPTZ, confirmed_by TEXT
```
*Current week = lowest unconfirmed `week_index`. Advances ONLY on manual confirmation ("confirm week complete"), never on a date. Confirming the final week marks the plan `completed` (client status unchanged). Weeks are un-confirmable; unconfirmed week qtys are editable.*

### Related Tables
- `client_addresses` - Multi-address per client (line1, line2, city, state, zip)
- `client_emrs` - EMR systems per client (vendor, details)

---

## Core Concepts

### Work Week
- **Monday-Friday** workweek
- All dates use **America/New_York** timezone
- Staff hours: **8 hours/day**

### Weekly Target Calculation
```
Final Target = Override (if exists) OR Baseline
Required = Final Target + Carry-in from last week
Remaining = Required - Completed this week
```

### Status (R/Y/G)
- **Red**: Has carry-in from previous week
- **Yellow**: >100 remaining per day
- **Green**: On pace

### SPH (Summaries Per Hour)
```
SPH = daily_completed / (staff_count × 8)
```

---

## Key Functions (script.js)

### Date Utilities
```javascript
ymdEST(d)              // Date → 'YYYY-MM-DD' in EST
todayEST()             // Today as Date at midnight EST
mondayOf(date)         // Get Monday of week
fridayEndOf(monday)    // Friday 23:59:59
toYMD(val)             // Coerce string/Date → 'YYYY-MM-DD'
```

### Business Logic
```javascript
// Find baseline for a specific week
pickBaselineForWeek(commitRows, clientId, refMon) → Number

// Find override for a specific week (or null)
overrideForWeek(overrideRows, clientId, refMon) → Number|null

// Get final target (override ?? baseline)
baseTargetFor(ovr, wk, clientId, weekMon) → Number

// Sum completions in date range
sumCompleted(rows, clientId, from, to) → Number

// Sum UTCs (Unable To Complete) for a client
sumUTCs(completions, clientId) → Number

// Check if client has started (has commitment or completions)
isStarted(clientId, commits, completions) → Boolean
```

### Page Loaders
```javascript
loadDashboard()      // Fetches data, renders KPIs + attention chips + test strip + due table
                     // (Build 3 removed the dashboard bar charts; Chart.js remains on
                     // client-detail and staffing only. Weeks Left is display-only:
                     // rollout plan remaining, else ceil(total remaining ÷ weekly target).)
loadClientsList()    // Renders clients table with filters
loadClientDetail()   // Renders single client view
loadPartnersPage()   // Renders partner tabs + table + PDF report UI
```

### Recommendations Engine
```javascript
allocatePlan(rows, days, options) → { slots, totals }
// Distributes work across days using scenarios:
// - 'even': Equal distribution
// - 'risk': Prioritize red/yellow status
// - 'frontload': More work early in week
// - 'capacity': Honor daily capacity limits
```

### Partner PDF Reports
```javascript
sumCompletedInMonth(comps, clientId, year, month) → Number
// Sum completions for a specific calendar month

sumCompletedInRange(comps, clientId, startDate, endDate) → Number
// Sum completions within a date range (YYYY-MM-DD strings)

generatePartnerPDF(partnerName, reportType, selectedClientIds, includeStatus) → void
// Generates branded landscape PDF with jsPDF + jspdf-autotable
// Columns: Client Name, Reported Lives, First Roster, EHR Access,
//          Eligible Lives, UTCs, Status (optional), [year-based completions]
// Report types: '2025', '2026ytd', 'combined'
// Includes totals row for numeric columns

getClientStatus(client, wk) → 'active' | 'paused_client' | 'paused_medsync' |
                               'awaiting_patients' | 'term' | 'contract_complete' | 'not_started'
// Reads clients.status (falls back to legacy booleans with a console warning).
// 'active' with no active commitment is returned as derived 'not_started'.
// Display labels live in STATUS_LABELS (e.g. awaiting_patients → "Awaiting Patients").

setClientStatus(clientId, status) → Promise<{error}>
// THE single write path for status: writes status + legacy booleans together (dual-write).

requestStatusChange(clientId, status, clientName) → Promise<boolean>
// Confirm-modal flow for Term / Contract Complete / Reactivate; resets the active
// baseline's start_week to the current week when reactivating.

getStatusBadgeHTML(status) → String
// Colored status badge (green/amber/blue/red=Term/teal=Contract Complete/gray)

// Rollout plans (Build 2)
rolloutProgress(plan, weeks) → { ws, confirmed, current, total, remaining, complete }
rolloutWeekQtys(pop, testQty, weeks) → { weeklyQty, qtys }  // ceil split, last week absorbs remainder
openRolloutModal(client) / createRolloutPlan(...)          // creation modal + 3 effects
confirmRolloutWeek / unconfirmRolloutWeek / editRolloutWeekQty / cancelRolloutPlan
renderRolloutCard(client, plans, weeks)                     // client-detail card

// Skip week (Build 6)
skippedBadgeHTML(note) → String            // gray "Skipped" pill (dashboard + client detail)
skipWeekForClients(ids, weekYMD, reason)   // upserts 0-qty weekly_overrides rows
openSkipWeekModal(client)                  // this/next week picker + bulk "all active" option
// Undo a skip: the override modal's "Remove override" button deletes the row.

wirePartnerReportUI() → void
// Wires up partner report form:
// - Populates client checklist when partner selected
// - Pre-checks Active/Awaiting Patients, unchecks Paused
// - Handles Select All / Deselect All
// - Validates partner, report type, and client selection
```

---

## Key Functions (staffing.js)

```javascript
fetchData(daysBack)                    // Get completions + snapshots
groupCompletionsByESTDay(comps)        // Map<'YYYY-MM-DD', total>
staffCountForDate(dateYMD, snapsSorted) // Lookup staff for date
buildDailySeriesEST(compsMap, snaps, days) // Build metrics arrays
// Returns: {datesYMD, completed, staff, hours, sph, weekend, skipped}
// skipped = true for weekends with no logged work

renderChart(datesYMD, sph, skipped)    // SPH trend chart (weekdays only)
// Filters out skipped days so chart shows smooth weekday trend
// Weekends with logged work still appear

renderTable(...)                       // Daily history table (all days)
// Shows all days with "(wknd)" markers for weekends

computeMetrics(sphSeries)              // {l7avg, l7p90, l30avg, l30p25}
recalcPlanner(metrics)                 // Calculate required staff
```

---

## State Management

### Global Variables (script.js)
```javascript
__weekOffset        // Week navigation (0 = this week, -1 = last, +1 = next)
__rowsForRec        // Cached data for recommendations modal
__dashboardSort     // {col: 'remaining', dir: 'desc'}
__dashboardRows     // Cached dashboard table data
__clientsCache      // {clients: [], wk: [], comps: []}
__clientsSort       // {col: 'name', dir: 'asc'}
```

### Data Flow
1. Page loads → `requireAuth()` checks session
2. Data fetched from Supabase
3. Results cached in global variables
4. DOM rendered with template literals
5. User actions → Supabase mutations → Re-fetch → Re-render

---

## Common Patterns

### Supabase Queries
```javascript
const supabase = await getSupabase();
if (!supabase) return toast.error('Supabase not configured.');

const { data, error } = await supabase
  .from('table')
  .select('columns')
  .eq('field', value);
```

### Modal Open/Close
```javascript
// Open
modal.classList.remove('hidden');
modal.classList.add('flex');

// Close
modal.classList.add('hidden');
modal.classList.remove('flex');
```

### Table Row Event Delegation
```javascript
tableBody.onclick = (e) => {
  const btn = e.target.closest('button[data-action]');
  if (!btn) return;
  // Handle action
};
```

### Loading States
```javascript
// For container elements (dashboard, partners)
showLoading('elementId', 'Loading message...');
// ... fetch data ...
hideLoading('elementId');

// For table bodies (show spinner row while loading)
showTableLoading(tbodyEl, colspan, 'Loading...');
// ... fetch data ...
// Then replace with actual rows
```

---

## Web Components

| Element | File | Attributes |
|---------|------|------------|
| `<app-navbar>` | navbar.js | - |
| `<kpi-card>` | kpi-card.js | label, value, hint |
| `<status-badge>` | status-badge.js | status (red/yellow/green) |
| `<app-footer>` | footer.js | - |
| `<log-modal>` | log-modal.js | - (form controlled via JS) |
| `<toast-container>` | toast.js | (auto-created) |

### Toast Usage
```javascript
import { toast } from './toast.js';
toast.success('Saved successfully');
toast.error('Failed to save');
toast.warning('Enter a value');
toast.info('No changes detected');
```

### Log Modal Usage
The `<log-modal>` component provides a reusable completion logging form. Include in HTML:
```html
<log-modal></log-modal>
<script type="module" src="./log-modal.js"></script>
```
Control via script.js `openLogModal(client)` and form submission handling.

---

## Important Gotchas

1. **Timezone**: All date logic uses EST (`America/New_York`). Use `ymdEST()` for consistency.

2. **Date columns**: Supabase DATE columns store 'YYYY-MM-DD' strings. Send dates as strings, not ISO timestamps.

3. **Foreign key naming**: Uses `client_fk` (not `client_id`) for foreign keys.

4. **Active commitments**: Filter by `active: true` to get current baseline.

5. **Carry-in**: Only calculated when there's an active baseline for the prior week.

6. **Weekend handling**: Weekends are skipped in SPH calculations unless work was logged.

7. **Paused clients**: Excluded from dashboard calculations. Resume resets start_week to current week.

8. **Awaiting Patients clients** (`status: 'awaiting_patients'`): Excluded from all active calculations. Display label is "Awaiting Patients" to indicate all received patients have been processed.

9. **Term / Contract Complete clients** (`status: 'term' | 'contract_complete'`): Terminal states. Excluded from dashboard targets/KPIs like paused/awaiting clients, but PRE-CHECKED on partner reports (they stay visible for reporting). Pause/Complete actions are hidden for them; "Reactivate" reverts to active and resets the baseline start_week.

10. **Dual-write rule**: Every status write must also set the legacy booleans (`completed`, `paused`, `pause_reason`) — the external COO Dashboard sync reads them. Use `setClientStatus()`; never update the booleans or `status` directly.

11. **Migrations**: SQL schema changes live in `migrations/` (run manually in the Supabase SQL editor). Back up affected tables first (`<table>_backup_YYYYMMDD` convention).

12. **Reconciliation adjustments (Build 6, 2026-07-15)**: `reconcile.html` writes one `completions` row per changed client with the DELTA between the operator-entered true lifetime total and the DB total. `qty_completed`/`qty_utc` may be **negative** (over-logged clients; no CHECK constraint blocks this). Rows are dated the **1st of the selected cutover month** (default 2026-07-01) so they land in that month's reporting and never touch the current week's weekly sums or carry-in (those windows only cover the current and prior Mon–Fri). Note tag format: `Reconciliation adjustment {YYYY-MM-DD} by {email}`; `inserted_by` is also set. The in-app "Recent reconciliations" list offers a per-batch undo (type UNDO). Manual undo SQL:
    ```sql
    -- Preview a batch first:
    SELECT * FROM completions
    WHERE note LIKE 'Reconciliation adjustment%'
      AND note = 'Reconciliation adjustment 2026-07-15 by info@medsyncorp.com'  -- exact tag
      AND occurred_on = '2026-07-01';                                            -- assigned month
    -- Then delete exactly those rows:
    DELETE FROM completions
    WHERE note = 'Reconciliation adjustment 2026-07-15 by info@medsyncorp.com'
      AND occurred_on = '2026-07-01';
    ```
    Ride-along caveat: July-dated adjustment rows flow into the CRM tracker-completions sync and appear in the staffing page's SPH series for that date.

13. **Date keys must use `toYMD`, never `toISOString` (Build 7, 2026-08-12)**: `todayEST()` and `mondayOf()` return Dates at **local** midnight. `.toISOString().slice(0,10)` converts to UTC first, so at any positive UTC offset (UTC+1 and east, including Asia/Kolkata where the JAWK team works) the key lands on the **previous day**. That silently broke every override and skip-week lookup for those users and made their writes land on Sunday, invisible to US users. Rule: any `YYYY-MM-DD` used as a **calendar-date key or a DATE column value** goes through `toYMD()`. `toISOString()` is still correct for genuine timestamps (`confirmed_at`) and export filenames. Same rule for comparisons: never compare `new Date(dateOnlyString)` (UTC midnight) against a local-midnight Date; compare normalised `YYYY-MM-DD` strings, which sort chronologically. See `startWeekDesc` in script.js.

14. **`start_week` snapping is FORWARD (Build 7)**: `pickBaselineForWeek` matches with `start_week <= refMon`, so a non-Monday `start_week` already takes effect on the first Monday **on or after** it (Sunday 2026-08-09 already behaves as the week of 2026-08-10). The `data-snap-monday` inputs therefore use `nextMondayOnOrAfter()`, not `mondayOf()`. Flooring would pull the baseline a week earlier and change the target. The 225 historical Sunday-dated `weekly_commitments` rows are harmless (absorbed by the `<=`) and are deliberately left alone.

15. **Deploy marker (Build 7)**: **bump `APP_VERSION` in `version.js` on every deploy.** `freshness.js` compares the bundled constant against the same file re-fetched with `cache: 'no-store'`, and shows a "newer version available, reload" banner on mismatch. Because the constant and the marker are the same file they cannot drift, so a false reload prompt is unreachable; forgetting to bump it just means the banner never appears.

16. **`pickBaselineForWeek` filters by `active` (open question)**: the function uses only currently-active baselines, so editing a client's weekly target rewrites past-week and carry-in math retroactively. An old comment claimed the opposite; the comment was corrected in Build 7 and the code deliberately was not. Changing it would move historical numbers and needs Matthew's decision.

17. **DO NOT revoke EXECUTE on `can_read` / `can_write` / `is_admin` / `current_app_role` (Build 9, 2026-08-12)**: Supabase's security advisor flags all four as WARN, "callable by the `authenticated` role as a SECURITY DEFINER function via `/rest/v1/rpc/...`", and the remediation link says to revoke EXECUTE. **Revoking it takes the entire application down.** RLS policy expressions are evaluated as the *querying* user, so every policy on every table calls these helpers as `authenticated`. Without EXECUTE the policies cannot evaluate and every signed-in user sees nothing and can write nothing. The grant is load-bearing, not an oversight. It is also safe: each function takes no arguments and returns only the caller's own role, which the caller already knows, so there is no other user's data to leak and no parameter to manipulate. **These four warnings are expected and permanent. Leave them.** The hook itself (`custom_access_token_hook`) is the opposite case: it IS revoked from `authenticated`/`anon`/`PUBLIC` and granted only to `supabase_auth_admin`, and that must stay so.

18. **Attribution is forward-only (Build 9)**: `inserted_by` (text, the signed-in email) is written on every insert into `completions`, `weekly_overrides` and `weekly_commitments` via `currentUserEmail()` in script.js. Rows created before Build 9 keep NULL and are **never backfilled**, because that would mean inventing an author. It is text rather than a FK to `auth.users` on purpose: it matches `rollout_weeks.confirmed_by`, and it keeps history readable after an account is retired (the shared login was retired in Build 9). Resume and reactivate only UPDATE `start_week`, so they deliberately preserve the original author.

19. **Skip week (Build 6)**: "Skip week…" on client detail (Weekly Targets card) writes a normal `weekly_overrides` row with `weekly_qty: 0` and note `Skipped: {reason}` — no new calculation paths. A 0-override renders as a **Skipped badge** (dashboard Due table + client-detail Override column); skipped clients stay visible on the dashboard even at 0 required. Bulk option applies the same upsert to every `status='active'` client. Carry-in semantics (unchanged code): debt owed from the prior week still applies DURING the skipped week; the following week's carry-in computes from the 0 target, so no new debt is created — note that carry-in never chains more than one week anywhere in this system. Undo: Edit target → **Remove override** (deletes the row; baseline applies again).

---

## Development Setup

1. Create `env.js` (gitignored - contains secrets):
```javascript
export const SUPABASE_URL = "https://YOUR-PROJECT.supabase.co";
export const SUPABASE_ANON_KEY = "YOUR-ANON-KEY";
```

2. Serve with any static server:
```bash
npx serve .
# or
python -m http.server 8000
```

3. Access at `http://localhost:PORT/login.html`

### Ignored Files (.gitignore)
- `.claude/` - Claude Code session data
- `env.js` - Contains Supabase credentials
- `.DS_Store`, `Thumbs.db` - OS-generated files

---

## Database Setup

Run in Supabase SQL Editor:
```sql
-- See README.md for full schema
-- Key tables: clients, weekly_commitments, weekly_overrides,
-- completions, staffing_snapshots, client_addresses, client_emrs
```

Enable RLS and add policies for authenticated users.

---

## Modification Guidelines

### Adding a New Page
1. Create `newpage.html` with standard structure
2. Include common modules in script tags
3. Add nav link in `navbar.js`
4. Add page-specific logic to `script.js` or new module

### Adding a Database Column
1. Add column in Supabase Table Editor
2. Update relevant queries in JS files
3. Update forms/displays as needed

### Adding a Web Component
1. Create `component-name.js` with class extending HTMLElement
2. Define `observedAttributes` if reactive
3. Register with `customElements.define()`
4. Import in HTML pages that use it

**Existing reusable components:**
- `<log-modal>` - Completion logging form (used on Dashboard, Client Detail)

### Modifying Calculations
- Weekly targets: `baseTargetFor()`, `pickBaselineForWeek()`
- Completions: `sumCompleted()`
- Status: Look for `status = carryIn > 0 ? 'red' : ...` pattern
- SPH: `buildDailySeriesEST()` in staffing.js

---

## Testing Checklist

When modifying core logic, verify:
- [ ] Dashboard KPIs calculate correctly
- [ ] Carry-in from previous week works
- [ ] Week navigation shows correct data
- [ ] Client create/edit/delete works
- [ ] Completion logging updates totals
- [ ] Paused clients excluded from dashboard
- [ ] Completed clients excluded appropriately
- [ ] SPH calculations respect staff snapshots
- [ ] Recommendations allocate correctly
