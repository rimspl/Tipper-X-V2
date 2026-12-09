-- 023_manager_scope_and_lifecycle.sql
-- One site = tyres.site_id. Current state = is_mounted. History = completed runs.
begin;

-- 1. Manager tyre records: strict site ownership + validated fields.
create or replace view public.v_manager_tyre_records as
with fitment_data as (
    select distinct on (tyre_id)
        tyre_id, activity_date as first_fitment_date,
        vehicle_id, position, rtd1, rtd2
    from public.tyre_activity_log
    where activity_type = 'FITMENT'
    order by tyre_id, activity_date asc, created_at asc
),
inspection_data as (
    select distinct on (tyre_id)
        tyre_id, activity_date as latest_inspection_date,
        rtd1 as latest_rtd1, rtd2 as latest_rtd2
    from public.tyre_activity_log
    where activity_type = 'INSPECTION'
      and (rtd1 between 0 and 100 or rtd2 between 0 and 100)
    order by tyre_id, activity_date desc, created_at desc
),
removal_data as (
    select distinct on (tyre_id)
        tyre_id, activity_date as removal_date,
        rtd1 as removal_rtd, removal_reason
    from public.tyre_activity_log
    where activity_type = 'REMOVAL'
    order by tyre_id, activity_date desc, created_at desc
),
evidence_candidates as (
    select distinct on (context_json->>'tyre_no')
        (context_json->>'tyre_no') as tyre_no_key, id as evidence_candidate_id
    from ops.offline_submissions
    order by context_json->>'tyre_no', created_at desc
),
odometer_data as (
    select distinct on (tyre_id)
        tyre_id, meter_reading as latest_odometer
    from public.tyre_activity_log
    where meter_reading is not null
      and meter_reading > 0
      and meter_reading <= 1000000
    order by tyre_id, activity_date desc, created_at desc
),
fitment_odometer as (
    select distinct on (tyre_id)
        tyre_id, meter_reading as fitment_odometer
    from public.tyre_activity_log
    where activity_type = 'FITMENT'
      and meter_reading is not null
      and meter_reading > 0
      and meter_reading <= 1000000
    order by tyre_id, activity_date asc, created_at asc
),
latest_activity_data as (
    select distinct on (tyre_id)
        tyre_id, activity_date as latest_activity_date
    from public.tyre_activity_log
    order by tyre_id, activity_date desc, created_at desc
)
select
    t.id,
    t.site_id,
    coalesce(t.make, 'MRF') as brand,
    coalesce(t.size, 'Unknown') as size,
    t.tyre_no,
    t.otd,
    case
        when lower(coalesce(t.status, '')) in ('scrapped','removed','retired') then t.status
        when t.current_vehicle_id is not null then 'Running'
        else 'Spare'
    end as status,
    case
        when t.current_vehicle_id is not null then coalesce(v_active.vehicle_no, 'Unassigned')
        else coalesce(v_historical.vehicle_no, 'Unassigned')
    end as truck,
    case
        when t.current_position is not null then t.current_position
        when fd.position is not null then fd.position
        else 'Stores'
    end as position,
    id_data.latest_inspection_date,
    id_data.latest_rtd1,
    id_data.latest_rtd2,
    fd.first_fitment_date,
    rd.removal_date,
    rd.removal_rtd,
    coalesce(rd.removal_reason, '') as removal_reason,
    coalesce(t.total_life_run, 0) as life_achieved,
    ec.evidence_candidate_id,
    fd.rtd1 as initial_rtd1,
    fd.rtd2 as initial_rtd2,
    od.latest_odometer,
    la.latest_activity_date,
    (t.current_vehicle_id is not null) as is_mounted,
    case
        when od.latest_odometer is not null
         and fo.fitment_odometer is not null
         and od.latest_odometer >= fo.fitment_odometer
        then od.latest_odometer - fo.fitment_odometer
        else 0
    end as current_run_life
from public.tyres t
left join fitment_data fd on fd.tyre_id = t.id
left join inspection_data id_data on id_data.tyre_id = t.id
left join removal_data rd on rd.tyre_id = t.id
    and rd.activity_date > fd.first_fitment_date
left join public.vehicles v_active on v_active.id = t.current_vehicle_id
left join public.vehicles v_historical on v_historical.id = fd.vehicle_id
left join evidence_candidates ec
    on public.normalize_tyre_serial(ec.tyre_no_key) = public.normalize_tyre_serial(t.tyre_no)
left join odometer_data od on od.tyre_id = t.id
left join fitment_odometer fo on fo.tyre_id = t.id
left join latest_activity_data la on la.tyre_id = t.id;

-- 2. Inspection records: tyre ownership, not vehicle ownership.
create or replace view public.v_manager_inspection_records as
select
    l.id,
    t.site_id,
    t.tyre_no,
    v.vehicle_no as truck,
    coalesce(l.position_code_norm, l.position) as position,
    l.activity_date as date,
    l.meter_reading as odometer,
    l.rtd1,
    l.rtd2,
    abs(coalesce(l.rtd1, 0) - coalesce(l.rtd2, 0)) as rtd_difference,
    coalesce(l.psi_found, l.psi_corrected) as psi,
    coalesce(l.remarks, '') as remarks,
    l.activity_type
from public.tyre_activity_log l
join public.tyres t on t.id = l.tyre_id
left join public.vehicles v on v.id = l.vehicle_id
where t.site_id is not null;

-- 3. Pressure events: tyre ownership + real readings only.
create or replace view public.v_manager_pressure_events as
select
    l.id,
    t.site_id,
    l.tyre_id,
    t.tyre_no,
    v.vehicle_no as truck,
    coalesce(l.position_code_norm, l.position) as position,
    l.activity_date as date,
    l.psi_found,
    l.psi_corrected
from public.tyre_activity_log l
join public.tyres t on t.id = l.tyre_id
left join public.vehicles v on v.id = l.vehicle_id
where l.activity_type in ('PRESSURE_CHECK','INSPECTION','FITMENT')
  and t.site_id is not null
  and (coalesce(l.psi_found, 0) > 0 or coalesce(l.psi_corrected, 0) > 0);

-- 4. Lifecycle runs: one row per completed fitment -> removal.
create or replace view public.v_manager_lifecycle_runs as
select
    t.site_id,
    r.tyre_id,
    t.tyre_no,
    coalesce(t.make, 'MRF') as brand,
    coalesce(t.size, 'Unknown') as size,
    f.activity_date as fitment_date,
    r.activity_date as removal_date,
    greatest(0, r.meter_reading - f.meter_reading) as life_achieved,
    f.rtd1 as initial_rtd,
    r.rtd1 as removal_rtd,
    coalesce(vf.vehicle_no, vt.vehicle_no, 'Unassigned') as truck,
    coalesce(r.removal_reason, '') as removal_reason
from public.tyre_activity_log r
join public.tyres t on t.id = r.tyre_id
join lateral (
    select l.activity_date, l.meter_reading, l.rtd1, l.vehicle_id
    from public.tyre_activity_log l
    where l.tyre_id = r.tyre_id
      and l.vehicle_id = r.vehicle_id
      and l.activity_type = 'FITMENT'
      and l.activity_date < r.activity_date
    order by l.activity_date desc, l.created_at desc
    limit 1
) f on true
left join public.vehicles vf on vf.id = f.vehicle_id
left join public.vehicles vt on vt.id = r.vehicle_id
where r.activity_type = 'REMOVAL'
  and t.site_id is not null
  and r.activity_date > f.activity_date
  and r.meter_reading is not null
  and f.meter_reading is not null
  and r.meter_reading >= f.meter_reading;

grant select on public.v_manager_tyre_records to authenticated;
grant select on public.v_manager_inspection_records to authenticated;
grant select on public.v_manager_pressure_events to authenticated;
grant select on public.v_manager_lifecycle_runs to authenticated;
grant all privileges on public.v_manager_lifecycle_runs to service_role;

notify pgrst, 'reload schema';
commit;
