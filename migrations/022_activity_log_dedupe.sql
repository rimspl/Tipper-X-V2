-- =====================================================================
-- Migration 022: DE-DUPLICATE THE TYRE ACTIVITY LEDGER
-- Run in Supabase SQL Editor on the live project.
--
-- Why:
--  * The activity ledger currently holds 13,120 rows. 2,838 of them are
--    exact duplicates: the same event was imported four times
--    (2026-07-31 10:47, 10:57, 12:19 and 2026-08-01 04:59).
--  * Those duplicate REMOVAL rows each carry life_achieved_in_this_run,
--    so the trigger public.trg_refresh_tyre_state_from_activity() summed
--    the same life four times into public.tyres.total_life_run. The
--    dashboard's average life was ~4x reality (352,320 km instead of
--    ~89,666 km), and the 12-month removal count was 445 instead of 253.
--
-- What this migration does:
--  1. Archives every duplicate row into ops.tyre_activity_log_dupes_20261207.
--  2. Deletes exactly the archived ids.
--  3. Snapshots public.tyres.total_life_run into ops.tyres_life_before_022
--     so the recompute is reversible too.
--  4. Recomputes total_life_run from the clean ledger via the existing
--     sync function.
--
-- Safety:
--  * Rows are only treated as duplicates when tyre, activity type, date,
--    position, vehicle, meter reading, RTD1/RTD2, PSI found/corrected,
--    life, removal reason, disposition, remarks and user are all identical.
--    Every duplicate group in the live data was created within 18 hours,
--    i.e. inside one of the four import passes.
--  * Both archive tables have RLS enabled and no anon/authenticated grants,
--    so they are only reachable by service_role.
--  * No view is dropped or replaced.
--  * Re-running is harmless: the archive insert uses ON CONFLICT (id), so
--    nothing is duplicated, and the delete only removes archived ids.
-- =====================================================================

begin;

-- ─────────────────────────────────────────────────────────────────────
-- 1. Archive the duplicates (reversible).
--    The archive table mirrors the ledger schema plus archived_at, and is
--    keyed on id so the same row can never be archived twice.
-- ─────────────────────────────────────────────────────────────────────
create table if not exists ops.tyre_activity_log_dupes_20261207 (
  like public.tyre_activity_log including defaults,
  archived_at timestamptz not null default now(),
  constraint tyre_activity_log_dupes_20261207_pkey primary key (id)
);

insert into ops.tyre_activity_log_dupes_20261207 (
  id, created_at, activity_date, tyre_id, vehicle_id, activity_type,
  position, position_code_norm, meter_reading, rtd1, rtd2,
  psi_found, psi_corrected, life_achieved_in_this_run,
  removal_reason, disposition, remarks, user_id,
  source_type, source_pk, projection_version, archived_at
)
select
  ranked.id, ranked.created_at, ranked.activity_date, ranked.tyre_id,
  ranked.vehicle_id, ranked.activity_type, ranked.position,
  ranked.position_code_norm, ranked.meter_reading, ranked.rtd1, ranked.rtd2,
  ranked.psi_found, ranked.psi_corrected, ranked.life_achieved_in_this_run,
  ranked.removal_reason, ranked.disposition, ranked.remarks, ranked.user_id,
  ranked.source_type, ranked.source_pk, ranked.projection_version, now()
from (
  select
    l.*,
    row_number() over (
      partition by
        l.tyre_id,
        l.activity_type,
        l.activity_date,
        coalesce(l.position_code_norm, ''),
        coalesce(l.position, ''),
        coalesce(l.vehicle_id, '00000000-0000-0000-0000-000000000000'::uuid),
        coalesce(l.meter_reading, -1),
        coalesce(l.rtd1, -1),
        coalesce(l.rtd2, -1),
        coalesce(l.psi_found, -1),
        coalesce(l.psi_corrected, -1),
        coalesce(l.life_achieved_in_this_run, -1),
        coalesce(l.removal_reason, ''),
        coalesce(l.disposition, ''),
        coalesce(l.remarks, ''),
        coalesce(l.user_id, '00000000-0000-0000-0000-000000000000'::uuid)
      order by l.created_at asc, l.id asc
    ) as rn
  from public.tyre_activity_log l
) ranked
where ranked.rn > 1
on conflict (id) do nothing;

-- Archive table must not be exposed to anon/authenticated.
alter table ops.tyre_activity_log_dupes_20261207 enable row level security;
revoke all on ops.tyre_activity_log_dupes_20261207 from anon, authenticated;
revoke all on ops.tyre_activity_log_dupes_20261207 from public;
grant select on ops.tyre_activity_log_dupes_20261207 to service_role;

-- ─────────────────────────────────────────────────────────────────────
-- 2. Delete exactly what was archived.
-- ─────────────────────────────────────────────────────────────────────
delete from public.tyre_activity_log l
using ops.tyre_activity_log_dupes_20261207 d
where l.id = d.id;

-- ─────────────────────────────────────────────────────────────────────
-- 3. Snapshot the current cached life values before recomputing them,
--    so the tyres table can be restored if the recompute is not wanted.
-- ─────────────────────────────────────────────────────────────────────
create table if not exists ops.tyres_life_before_022 as
select id, tyre_no, status, total_life_run
from public.tyres;

alter table ops.tyres_life_before_022 enable row level security;
revoke all on ops.tyres_life_before_022 from anon, authenticated;
revoke all on ops.tyres_life_before_022 from public;
grant select on ops.tyres_life_before_022 to service_role;

-- ─────────────────────────────────────────────────────────────────────
-- 4. Recompute the cached tyre life from the clean ledger.
--    This is the same function the ledger trigger already calls, so the
--    result matches what a fresh insert would have produced.
-- ─────────────────────────────────────────────────────────────────────
select public.sync_tyre_state_cache_from_ledger(null);

notify pgrst, 'reload schema';

commit;

-- ─────────────────────────────────────────────────────────────────────
-- Verification (run after; expected values on the live project)
-- ─────────────────────────────────────────────────────────────────────
-- select count(*) from public.tyre_activity_log;                                  -- 10,282
-- select count(*) from public.tyre_activity_log where activity_type = 'REMOVAL';  -- 439
-- select count(*) from ops.tyre_activity_log_dupes_20261207;                      -- 2,838
-- select count(*) from ops.tyres_life_before_022;                                 -- 661
-- select tyre_no, status, total_life_run from public.tyres where tyre_no = 'ICN0247T2A'; -- 98,100
-- select tyre_no, total_life_run from public.tyres where tyre_no = 'DCP0118S1A';          -- 63,710
--
-- Rollback (only if needed). Restores both the ledger rows and the cached
-- life values, then recomputes once more so the two agree.
-- ─────────────────────────────────────────────────────────────────────
-- insert into public.tyre_activity_log
-- select id, created_at, activity_date, tyre_id, vehicle_id, activity_type,
--        position, position_code_norm, meter_reading, rtd1, rtd2,
--        psi_found, psi_corrected, life_achieved_in_this_run,
--        removal_reason, disposition, remarks, user_id,
--        source_type, source_pk, projection_version
-- from ops.tyre_activity_log_dupes_20261207
-- on conflict do nothing;
--
-- update public.tyres t
-- set total_life_run = b.total_life_run
-- from ops.tyres_life_before_022 b
-- where b.id = t.id;
--
-- select public.sync_tyre_state_cache_from_ledger(null);
