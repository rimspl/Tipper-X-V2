-- 024_data_integrity_cleanup.sql
-- Run after audit backups. Site-scoped. No deletes without a backup.
begin;

create schema if not exists audit;

create table if not exists audit.data_cleanup_log_20261209 (
    id bigserial primary key,
    table_name text not null,
    row_id uuid,
    reason text not null,
    old_value jsonb,
    new_value jsonb,
    created_at timestamptz default now()
);

create table if not exists audit.mrf_history_tyres_20261209 (tyre_no text primary key);

-- 1. Adopt the 80 historical MRF tyres as site history.
update public.tyres t
set site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66',
    status = 'Scrapped',
    current_vehicle_id = null
where t.site_id is null
  and t.tyre_no in (select tyre_no from audit.mrf_history_tyres_20261209);

-- 2. Quarantine same-day removals.
update public.tyre_activity_log r
set activity_type = 'REMOVAL_INVALID',
    remarks = coalesce(r.remarks, '') || ' [quarantined: removal on fitment date]'
where r.activity_type = 'REMOVAL'
  and r.tyre_id in (
      select id from public.tyres
      where site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
  )
  and exists (
      select 1 from public.tyre_activity_log f
      where f.tyre_id = r.tyre_id
        and f.activity_type = 'FITMENT'
        and f.activity_date = r.activity_date
  );

-- 3. Recompute removal life for real completed runs.
with paired as (
    select r.id,
           r.meter_reading - f.meter_reading as life
    from public.tyre_activity_log r
    join lateral (
        select l.meter_reading
        from public.tyre_activity_log l
        where l.tyre_id = r.tyre_id
          and l.activity_type = 'FITMENT'
          and l.activity_date <= r.activity_date
          and l.meter_reading is not null
        order by l.activity_date desc, l.created_at desc
        limit 1
    ) f on true
    where r.activity_type = 'REMOVAL'
      and r.tyre_id in (
          select id from public.tyres
          where site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
      )
      and r.meter_reading is not null
      and f.meter_reading is not null
      and r.meter_reading >= f.meter_reading
)
update public.tyre_activity_log t
set life_achieved_in_this_run = p.life
from paired p
where t.id = p.id
  and coalesce(t.life_achieved_in_this_run, 0) <= 0;

-- 4. Roll tyre totals from valid removals only.
update public.tyres t
set total_life_run = coalesce((
    select sum(l.life_achieved_in_this_run)
    from public.tyre_activity_log l
    where l.tyre_id = t.id
      and l.activity_type = 'REMOVAL'
), 0)
where t.site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66';

-- 5a. Corrupt odometer readings.
insert into audit.data_cleanup_log_20261209(table_name, row_id, reason, old_value)
select 'tyre_activity_log', l.id, 'odometer > 1,000,000', jsonb_build_object('meter_reading', l.meter_reading)
from public.tyre_activity_log l
join public.tyres t on t.id = l.tyre_id
where t.site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
  and l.meter_reading > 1000000;

update public.tyre_activity_log l
set meter_reading = null
from (
    select l2.id
    from public.tyre_activity_log l2
    join public.tyres t on t.id = l2.tyre_id
    where t.site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
      and l2.meter_reading > 1000000
) b
where l.id = b.id;

-- 5b. Zero odometer on inspections/pressure checks.
update public.tyre_activity_log l
set meter_reading = null
where l.activity_type in ('INSPECTION','PRESSURE_CHECK')
  and l.meter_reading = 0
  and l.tyre_id in (
      select id from public.tyres
      where site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
  );

-- 5c. Out-of-range tread.
update public.tyre_activity_log l
set rtd1 = case when l.rtd1 between 0 and 100 then l.rtd1 else null end,
    rtd2 = case when l.rtd2 between 0 and 100 then l.rtd2 else null end
where l.tyre_id in (
    select id from public.tyres
    where site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
);

-- 5d. Zero-PSI placeholders.
update public.tyre_activity_log l
set psi_found = null,
    psi_corrected = null
where l.activity_type in ('PRESSURE_CHECK','INSPECTION')
  and coalesce(l.psi_found, 0) <= 0
  and coalesce(l.psi_corrected, 0) <= 0
  and l.tyre_id in (
      select id from public.tyres
      where site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
  );

-- 6. Delete duplicate activity rows, keep the earliest created_at.
with ranked as (
    select l.id,
           row_number() over (
               partition by l.tyre_id, l.activity_type, l.activity_date,
                            coalesce(l.meter_reading, -1),
                            coalesce(l.rtd1, -1),
                            coalesce(l.rtd2, -1),
                            coalesce(l.psi_found, -1),
                            coalesce(l.psi_corrected, -1)
               order by l.created_at asc, l.id asc
           ) as rn
    from public.tyre_activity_log l
    join public.tyres t on t.id = l.tyre_id
    where t.site_id = 'f8d09fa7-04e9-4429-b394-b969f1ea9a66'
)
delete from public.tyre_activity_log l
using ranked r
where l.id = r.id and r.rn > 1;

notify pgrst, 'reload schema';
commit;
