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
- Fleet health score: **70** (GOOD band) after render-race fix; mounted real fleet of **185** tyres: **49 Critical / 51 Watch / 85 Healthy** (remaining-tread based).
- Historical MRF tyres: **80** (`tyre-cards.json`), **173 fitments**, **150 removals**, all removal life values were **0** → corrected completed runs: **150 runs**, all <45,000 km, median **14,372 km**, total life **2,336,723 km** → tyre-life loss ≈ **₹44 lakh**.

## 5. Work streams and status

1. **FDR takedown** — ✅ done (404-verified, one page, no GitHub mention).
2. **Owner walkthrough** — ✅ 4-page cue card + 7 inline screenshots (`mails/screens/`); still pending regeneration after health 45→70 / new numbers.
3. **Owner one-pager** — ✅ 1 page; pending loss-figure update if it quotes ₹21/₹57 lakh.
4. **Fleet health visibility** — ✅ fixed (score 70, full re-render, retry, null handling).
5. **Five chart issues + contradictions** — 🔴 **In progress**: audit done; Excel math fixed (✅ verified 0 negatives); DB migrations written (⏳ SQL not yet applied); frontend patches pending; Playwright gates pending; deploy pending.

## 6. Current execution-session status (2026-12-09)

- **Complete:** freeze/record counts; Excel backups; Excel negative-value fixes + verification; migration files `023` & `024` authored.
- **Blocked:** applying SQL to Supabase (see §7).
- **Pending:** apply 024 → 023; run SQL assertions; frontend patches; Playwright verification; commit/push/deploy; walkthrough regeneration; one-pager update.

## 7. Blocker / open item

- No executable SQL-write route found yet (management API JWT verification failure; pg-meta 404s; dashboard headless login hang). Exact failing endpoints and diagnostics are in the session log under `C:\Users\DX_User.DESKTOP-BHJA0OL\AppData\Local\Temp\opencode\` (`step1_*`, `tmp_exec_*`).

## 8. Immediate next steps

1. Resolve/execute Supabase SQL (backups → 024 → 023 → assertions).
2. Frontend patches (dashboard/data-service/upload-service/homepage-overview/index.html).
3. Playwright chart gates + screenshots (`mails/screens/_after/`).
4. Deploy via CI/CD, verify live `/manager`.
5. Regenerate 4-page walkthrough (health 70, 150 runs, ₹44 lakh).
6. Update one-pager if needed.

---

*End of handoff document.*
