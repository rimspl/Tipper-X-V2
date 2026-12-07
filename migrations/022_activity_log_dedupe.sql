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
--  1. Copies every row it is about to remove into an archive table in the
--     ops schema, so the change is fully reversible.
--  2. Deletes exactly those archived rows (matched by id).
--  3. Recomputes public.tyres.total_life_run from the de-duplicated ledger
--     by calling the existing sync function.
--
-- Safety:
--  * Rows are only treated as duplicates when tyre, activity type, date,
--    position, vehicle, meter reading, RTD1/RTD2, PSI found/corrected,
--    life, removal reason, disposition, remarks and user are all identical.
--    Every duplicate group in the live data was created within 18 hours,
--    i.e. inside one of the four import passes.
--  * No view is dropped or replaced.
--  * Re-running is harmless: the archive table keeps growing only if new
--    duplicates appear, and the delete matches nothing once clean.
-- =====================================================================

begin;

-- 1. Archive the duplicates (reversible).
create table if not exists ops.tyre_activity_log_dupes_20261207 as
with ranked as (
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
)
select * from ranked where rn > 1;

-- 2. Delete exactly what was archived.
delete from public.tyre_activity_log l
using ops.tyre_activity_log_dupes_20261207 d
where l.id = d.id;

-- 3. Recompute the cached tyre life from the clean ledger.
--    This is the same function the ledger trigger already calls, so the
--    result matches what a fresh insert would have produced.
select public.sync_tyre_state_cache_from_ledger(null);

-- 4. Grants + schema reload (AGENTS.md rule).
grant select on ops.tyre_activity_log_dupes_20261207 to service_role;

notify pgrst, 'reload schema';

commit;

-- ─────────────────────────────────────────────────────────────────────
-- Verification (run after; expected values on the live project)
-- ─────────────────────────────────────────────────────────────────────
-- select count(*) from public.tyre_activity_log;                               -- 10,282
-- select count(*) from public.tyre_activity_log where activity_type = 'REMOVAL'; -- 439
-- select count(*) from ops.tyre_activity_log_dupes_20261207;                   -- 2,838
-- select tyre_no, status, total_life_run from public.tyres where tyre_no = 'ICN0247T2A'; -- 98,100
-- select tyre_no, total_life_run from public.tyres where tyre_no = 'DCP0118S1A';         -- 63,710
--
-- Rollback (only if needed):
-- insert into public.tyre_activity_log
-- select id, created_at, activity_date, tyre_id, vehicle_id, activity_type,
--        position, position_code_norm, meter_reading, rtd1, rtd2,
--        psi_found, psi_corrected, life_achieved_in_this_run,
--        removal_reason, disposition, remarks, user_id,
--        source_type, source_pk, projection_version
-- from ops.tyre_activity_log_dupes_20261207
-- on conflict do nothing;
-- select public.sync_tyre_state_cache_from_ledger(null);
