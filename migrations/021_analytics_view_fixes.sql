-- =====================================================================
-- Migration 021: ANALYTICS VIEW CORRECTIONS
-- Run in Supabase SQL Editor on the live project.
--
-- Why:
--  * v_defect_trend_by_position used a 90-day window. The fleet's real
--    inspection volume is older, so the table showed a single position.
--    Also, FITMENT rows (no PSI) inflated "total events" and diluted the
--    defect rate. 180 days + PSI-only rows gives a usable trend.
--  * v_removal_reasons_pie used a 90-day window and returned no rows even
--    though 12 months of removals exist. Reasons are also free text, so
--    they are normalised here into a small, client-friendly set.
--  * service_role needs an explicit GRANT on ops.offline_submissions for
--    v_manager_tyre_records / v_tyre_age_distribution to be readable by
--    server-side jobs (service_role bypasses RLS but not table grants).
--
-- This migration is additive: it only replaces views and adds grants.
-- No table data is changed.
-- =====================================================================

-- ─────────────────────────────────────────────────────────────────────
-- 1. DEFECT TREND BY POSITION (rolling 180 days)
--    A "defect" is a real pressure reading below 85% of the site target.
--    PSI 0 / NULL means "not captured" and is not a defect.
--
-- NOTE: CREATE OR REPLACE VIEW cannot rename columns, so rename the previous
-- definition out of the way first (safer than DROP: the old definition can be
-- renamed back if needed) and then create the corrected views with new names.
-- ─────────────────────────────────────────────────────────────────────
alter view public.v_defect_trend_by_position rename to v_defect_trend_by_position_pre_021;
create view public.v_defect_trend_by_position as
with site_targets as (
  select id as site_id,
         coalesce(pressure_base_psi, 120) as target_psi
  from public.sites
)
select
  v.site_id,
  v.vehicle_no,
  coalesce(l.position_code_norm, l.position) as position_code,
  count(*) filter (
    where coalesce(l.psi_corrected, l.psi_found) > 0
      and coalesce(l.psi_corrected, l.psi_found) < 0.85 * coalesce(st.target_psi, 120)
  ) as defect_count_window,
  count(*) as total_events_window,
  count(*) filter (
    where coalesce(l.psi_corrected, l.psi_found) > 0
  ) as pressure_readings_window,
  180 as window_days
from public.tyre_activity_log l
join public.vehicles v on v.id = l.vehicle_id
left join site_targets st on st.site_id = v.site_id
where l.activity_type in ('INSPECTION', 'PRESSURE_CHECK')
  and l.activity_date >= now() - interval '180 days'
group by v.site_id, v.vehicle_no, coalesce(l.position_code_norm, l.position)
order by defect_count_window desc, total_events_window desc
limit 100;

-- ─────────────────────────────────────────────────────────────────────
-- 2. REMOVAL REASONS (rolling 12 months, normalised)
-- ─────────────────────────────────────────────────────────────────────
alter view public.v_removal_reasons_pie rename to v_removal_reasons_pie_pre_021;
create view public.v_removal_reasons_pie as
with removal_rows as (
  select
    v.site_id,
    case
      when lower(coalesce(l.removal_reason, '')) like '%burst%' then 'Burst'
      when lower(coalesce(l.removal_reason, '')) like '%cut%' then 'Cut'
      when lower(coalesce(l.removal_reason, '')) like '%impact%' then 'Impact Damage'
      when lower(coalesce(l.removal_reason, '')) like '%uneven%' then 'Uneven Wear'
      when lower(coalesce(l.removal_reason, '')) like '%wear%' then 'Normal Wear'
      when lower(coalesce(l.removal_reason, '')) like '%repair%' then 'For Repair'
      when lower(coalesce(l.removal_reason, '')) like '%spare%' then 'Spare'
      when lower(coalesce(l.removal_reason, '')) like '%running%' then 'Running'
      when lower(coalesce(l.removal_reason, '')) like '%zambia%'
        or lower(coalesce(l.removal_reason, '')) like '%shift%'
        or lower(coalesce(l.removal_reason, '')) like '%transfer%' then 'Transferred'
      when nullif(trim(l.removal_reason), '') is not null then initcap(trim(l.removal_reason))
      when lower(coalesce(l.disposition, '')) like '%scrap%' then 'Scrap (reason not recorded)'
      when lower(coalesce(l.disposition, '')) like '%spare%' then 'Spare'
      when lower(coalesce(l.disposition, '')) like '%repair%' then 'For Repair'
      when lower(coalesce(l.disposition, '')) like '%running%' then 'Running'
      else 'Not specified'
    end as reason
  from public.tyre_activity_log l
  join public.vehicles v on v.id = l.vehicle_id
  where l.activity_type = 'REMOVAL'
    and l.activity_date >= now() - interval '12 months'
)
select
  site_id,
  reason,
  count(*) as count,
  round(
    count(*)::numeric / nullif(sum(count(*)) over (partition by site_id), 0) * 100,
    1
  ) as pct,
  12 as window_months
from removal_rows
group by site_id, reason
order by count desc;

-- ─────────────────────────────────────────────────────────────────────
-- 3. GRANTS (AGENTS.md rule: explicit grants for every object)
-- ─────────────────────────────────────────────────────────────────────
grant select on public.v_defect_trend_by_position to authenticated;
grant select on public.v_removal_reasons_pie to authenticated;
grant all privileges on public.v_defect_trend_by_position to service_role;
grant all privileges on public.v_removal_reasons_pie to service_role;

-- Needed by v_manager_tyre_records -> v_tyre_age_distribution.
grant select on ops.offline_submissions to service_role;

notify pgrst, 'reload schema';
