# DynaHaul X — Work Handoff Document

**Project:** DynaHaul X / Tipper X — Tyre fleet management dashboard + owner walkthrough
**Handoff date:** 2026-12-09
**Handoff phase:** Data integrity execution (Phase 1–2 of the execution plan) — in progress
**Source plan:** `C:\Users\DX_User.DESKTOP-BHJA0OL\.opencode\plan\Tipper-Data-Integrity-Execution-Plan.md`

---

## 1. Purpose of this handoff

This document consolidates **all work, findings, file paths, directories, and current execution state** for the DynaHaul X software project, so any future session (human or agent) can resume without re-deriving context.

---

## 2. Project root

`D:\DX_User\Data_Abhishek\Abhishek\Dynahaul given by Amit sir 15july\Tipper demo`

Key sub-folders:

| Folder | Purpose |
|---|---|
| `manager/` | Manager dashboard frontend (React via CDN/JS; key files: `src/pages/dashboard.js`, `src/services/data-service.js`, `src/services/upload-service.js`, `src/pages/homepage-overview.js`, `src/data/tyre-cards.js/.json`) |
| `migrations/` | Supabase SQL migrations (latest: `022_activity_log_dedupe.sql`) |
| `mails/` | Owner-facing docs: walkthrough cue card, owner one-pager, `screens/` (inline screenshots) |
| `meetings_regarding_pressure/` | Screenshot capture tooling (`demo 14oct/capture_live_screenshots.py`) |
| `GRN data given by Chaudhary/` | Source GRN workbooks + `_original_20261209/` backups + `GRN_Data_Audit_2026-12-09.xlsx` |
| `blueprint/` | Blueprint docs (`handoff/`, `DynaHaul_X_Final_Blueprint.docx`, etc.) |
| `scripts/` | Local Python/SQL helper scripts (`fix_grn_excel_math.py`) |
| `.github/workflows/ci-cd.yml` | CI + Vercel deploy on push to `main` |
| `package.json`, `vercel.json`, `server.js` | Deploy/runtime entry |

## 3. Live systems

- **Live site:** `https://dynahaul-xb2.vercel.app/manager` → redirects to `https://dynahaul-xv2.vercel.app/manager`
- **Supabase project:** `https://ajbbcoygzoxdtejvhbfq.supabase.co`
- **Manager login:** `dxuser1.rimspl@gmail.com` / OTP `959895`
- **Git:** `rimspl/Tipper-X-V2` (`main`), branch used for work: `data-integrity-20261209`

## 4. Data state (as of execution session 2026-12-09)

- `public.tyres`: **661 rows** — current site `f8d09fa7-04e9-4429-b394-b969f1ea9a66` (**188** tyres, **185** mounted, all `otd=0`/`total_life_run=0`), archive site `4a68fb71-9822-47b2-b07b-03f5b9eeee39` (**350** tyres), unowned **123**.
- `public.tyre_activity_log`: **10,282** rows; corrupt readings (odometer >1,000,000; zeros; zero PSI; duplicates) previously identified.
- `public.fuel_trip_entries`: **630** rows; `public.sites`: **2**.
- Fleet health score: **70** (GOOD band) after render-race fix; mounted real fleet of **185** tyres: **48 Critical / 51 Watch / 85 Healthy** distinct serials (remaining-tread based; one duplicate serial among 185 mounted rows).
- Historical MRF tyres: **80** (`tyre-cards.json`), **173 fitments**, **150 removals**, all removal life values were **0** → corrected completed runs: **150 runs**, all <45,000 km, median **14,067 km**, total life **2,336,723 km** → tyre-life loss **₹44,13,277**.

## 5. Work streams and status

1. **FDR takedown** — ✅ done (404-verified, one page, no GitHub mention).
2. **Owner walkthrough** — ✅ regenerated 2026-12-09: 4 pages, 7 fresh inline screenshots (`mails/screens/`, pre-change copies in `mails/audit_20261209/_before_screens/`); health 70, 150 runs, ₹44L.
3. **Owner one-pager** — ✅ updated 2026-12-09 (₹89L headline, health 70, ₹53.4L rubber, ₹9.8L pressure, 150 runs); verified 1 page.
4. **Fleet health visibility** — ✅ fixed (score 70, full re-render, retry, null handling).
5. **Five chart issues + contradictions** — ✅ **complete & deployed** (see §6). Live values: Running 48/51/85; Forecast Sep 34/Oct 34/Nov 34/Dec 33/Jan 36/Feb 13; Pressure-Wear 0.30/0.31/0.32/0.26; Scrap 150 below target (Jan 1, Feb 4, Mar 62, Apr 25, May 32, Jun 15, Jul 6, Aug 5); Fuel chart renamed; Savings tyre-life loss ₹44,13,277, total impact −₹89,11,775.

## 6. Execution-session outcome (2026-12-09) — COMPLETE

- **Complete:** freeze/record counts; Excel backups; Excel negative-value fixes + verification (0 negatives in all 3 workbooks; Repair rows 925/1245 cleared); migration files `023`/`024` authored & committed; DB cleanup executed; frontend patches; Playwright local + live chart gates; deploy (commit `81dc031` → merge `13da9b7` on `main`, Vercel live); walkthrough regenerated (4 pp); one-pager updated (1 p); verification record at `mails/audit_20261209/verification_20261209.txt`.
- **Method deviation (important):** Supabase DDL/SQL execution was unreachable (Management API JWT failure, pg-meta 404s, dashboard headless hang). Data cleanup was executed via PostgREST service_role (`scripts/db_cleanup_rest.py`: adopt 80 hist tyres as Scrapped/unmounted, null corrupt odometers, delete 9 duplicates, recompute removal life, roll up `total_life_run`) and site-scoping/lifecycle pairing implemented in the frontend (`data-service.js` fetches `public.tyres` ownership and pairs runs client-side). Migrations `023`/`024` remain committed for a future DDL apply; they are **not required** for the current behaviour.
- **Correction caught during execution:** naive same-day-removal deletion wrongly flagged 32 legitimate same-day turnovers. All 52 rows were restored from backup; pairing is by (tyre, vehicle) with fitment date < removal date, reproducing the MRF card ground truth exactly (150 runs, median 14,067, sum 2,336,723). Same-day first-fitment artifacts on the current fleet remain in the DB but are excluded by the pairing rule.

## 7. Remaining open items (non-blocking)

- Apply `migrations/023` DDL when a Supabase SQL path is available (optional hardening; frontend already scopes correctly). Note 023's lifecycle view pairs by tyre only — update it to (tyre, vehicle) pairing before applying, or it will diverge from the frontend numbers.
- One duplicate tyre serial exists among the 185 mounted rows (charts count 184 distinct serials). Clean up before any audited use.
- Overview "Savings Achieved" card shows "—" because it only counts above-target gains; the Savings tab shows the full loss picture. Acceptable, but consider surfacing net impact on the card.
- Upload unit guard (reject hours-as-km at the header level) not implemented — headers are lost by the time rows reach `uploadActivityData`. Range/ownership/null guards are in.

## 8. Immediate next steps

1. (Optional) Apply corrected `023` DDL via SQL Editor when access allows; re-run `scripts/verify_dashboard_charts.py` against live after any DDL change.
2. Clean the duplicate mounted serial.
3. Owner demo: use `mails/Tipper_Owner_Walkthrough_Cue_Card_2026-12-09.docx` + `mails/Tipper_Owner_One_Pager_2026-12-09.docx`; archive set in `mails/audit_20261209/`.

---

*End of handoff document.*
