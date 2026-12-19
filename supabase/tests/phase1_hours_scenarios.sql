-- Phase 1 hours-rule scenarios. Run against the LOCAL database only, after
-- `npx supabase db reset`:
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -f supabase/tests/phase1_hours_scenarios.sql
-- Runs in a transaction and rolls back, so it leaves no data behind.
-- Week under test: Mon 2026-12-07 .. Sun 2026-12-13.
--   Employee (b4) at Client A - India; Manager (b3) at Client A - Philippines.
--   India holiday Wed 12-09; Philippines holiday Thu 12-10.

begin;

insert into public.clients (id, name, external_client_id)
values ('00000000-0000-0000-0000-0000000c0001', 'Client A', 'billing-client-a');

insert into public.client_sites (id, client_id, name, country_code, timezone) values
  ('00000000-0000-0000-0000-0000000c0011', '00000000-0000-0000-0000-0000000c0001', 'India', 'IN', 'Asia/Kolkata'),
  ('00000000-0000-0000-0000-0000000c0012', '00000000-0000-0000-0000-0000000c0001', 'Philippines', 'PH', 'Asia/Manila');

insert into public.holiday_calendar (holiday_date, name, client_site_id) values
  ('2026-12-09', 'India site holiday', '00000000-0000-0000-0000-0000000c0011'),
  ('2026-12-10', 'Philippines site holiday', '00000000-0000-0000-0000-0000000c0012'),
  ('2026-12-08', 'Company-wide holiday (internal staff only)', null);

-- Mon-Fri 09:00-17:00 schedules.
do $$
declare
  v_emp record;
  v_version uuid;
begin
  for v_emp in select * from (values
    ('00000000-0000-0000-0000-0000000000b4'::uuid, 'Asia/Kolkata'),
    ('00000000-0000-0000-0000-0000000000b3'::uuid, 'Asia/Manila')
  ) as t(id, tz) loop
    insert into public.employee_schedule_versions (employee_id, working_timezone, effective_from, status, created_by)
    values (v_emp.id, v_emp.tz, '2026-01-01', 'approved', v_emp.id)
    returning id into v_version;

    insert into public.employee_schedule_days (schedule_version_id, iso_weekday, is_working_day, login_time, logout_time)
    select v_version, d, d <= 5, case when d <= 5 then time '09:00' end, case when d <= 5 then time '17:00' end
    from generate_series(1, 7) as d;
  end loop;
end $$;

-- Assignments (trigger regenerates timesheets).
insert into public.employee_assignments (employee_id, client_site_id, effective_from) values
  ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000c0011', '2026-12-01'),
  ('00000000-0000-0000-0000-0000000000b3', '00000000-0000-0000-0000-0000000c0012', '2026-12-01');

-- Friday leave: client-approved for the employee, not client-approved for the manager.
insert into public.leave_requests (employee_id, leave_type_id, start_date, end_date, reason, status, manager_status, client_approved)
values
  ('00000000-0000-0000-0000-0000000000b4', 'f4c3b155-e423-4e80-a843-e36f263b5fa1', '2026-12-11', '2026-12-13', 'test', 'approved', 'approved', true),
  ('00000000-0000-0000-0000-0000000000b3', 'f4c3b155-e423-4e80-a843-e36f263b5fa1', '2026-12-11', '2026-12-11', 'test', 'approved', 'approved', false);

select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b4', '2026-12-07');
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b3', '2026-12-07');

-- Nothing is pre-filled any more: scheduled days start without hours.
select 'no pre-filled hours' as scenario,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as result
from public.timesheet_entries
where employee_id in ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000b3')
  and work_date between '2026-12-07' and '2026-12-13'
  and actual_login_at is not null;

-- Both people fill in their scheduled days with the scheduled times.
update public.timesheet_entries
set actual_login_at = scheduled_login_at, actual_logout_at = scheduled_logout_at,
    day_status = 'worked', manually_modified = true
where employee_id in ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000b3')
  and work_date between '2026-12-07' and '2026-12-13'
  and day_status = 'missing_entry';

-- Employee edits: Mon 10h (2h overtime), works the India holiday Wed 4h.
update public.timesheet_entries
set actual_login_at = '2026-12-07 09:00 Asia/Kolkata', actual_logout_at = '2026-12-07 19:00 Asia/Kolkata',
    day_status = 'modified', manually_modified = true
where employee_id = '00000000-0000-0000-0000-0000000000b4' and work_date = '2026-12-07';

update public.timesheet_entries
set actual_login_at = '2026-12-09 10:00 Asia/Kolkata', actual_logout_at = '2026-12-09 14:00 Asia/Kolkata',
    day_status = 'worked_non_scheduled', manually_modified = true
where employee_id = '00000000-0000-0000-0000-0000000000b4' and work_date = '2026-12-09';

-- Results vs expected.
with expected(emp, work_date, status, worked, paid, billable, overtime, holiday_work, leave, is_holiday) as (values
  ('employee', date '2026-12-07', 'modified',        10.00, 8.00, 8.00, 2.00, 0.00, 0.00, false),
  ('employee', date '2026-12-08', 'worked',           8.00, 8.00, 8.00, 0.00, 0.00, 0.00, false), -- company holiday ignored: assigned to a site
  ('employee', date '2026-12-09', 'worked_non_scheduled', 4.00, 8.00, 0.00, 0.00, 4.00, 0.00, true), -- India holiday worked: billable only once the overtime is approved (Phase 2)
  ('employee', date '2026-12-10', 'worked',           8.00, 8.00, 8.00, 0.00, 0.00, 0.00, false), -- PH holiday does not apply to India
  ('employee', date '2026-12-11', 'approved_leave',   0.00, 8.00, 8.00, 0.00, 0.00, 8.00, false), -- client-approved leave
  ('employee', date '2026-12-12', 'approved_leave',   0.00, 8.00, 0.00, 0.00, 0.00, 8.00, false), -- leave on non-working day: paid, not billable
  ('manager',  date '2026-12-09', 'worked',           8.00, 8.00, 8.00, 0.00, 0.00, 0.00, false),
  ('manager',  date '2026-12-10', 'company_holiday',  0.00, 8.00, 0.00, 0.00, 0.00, 0.00, true),  -- PH holiday, not worked
  ('manager',  date '2026-12-11', 'approved_leave',   0.00, 8.00, 0.00, 0.00, 0.00, 8.00, false)  -- leave not client-approved
),
actual as (
  select case e.employee_id when '00000000-0000-0000-0000-0000000000b4' then 'employee' else 'manager' end as emp,
         e.work_date, e.day_status, e.hours_worked, e.paid_hours, e.billable_hours,
         e.overtime_hours, e.holiday_work_hours, e.leave_hours, e.is_holiday
  from public.timesheet_entries e
  where e.employee_id in ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000b3')
    and e.work_date between '2026-12-07' and '2026-12-13'
)
select x.emp, x.work_date,
       case when (a.day_status, a.hours_worked, a.paid_hours, a.billable_hours, a.overtime_hours, a.holiday_work_hours, a.leave_hours, a.is_holiday)
               = (x.status, x.worked, x.paid, x.billable, x.overtime, x.holiday_work, x.leave, x.is_holiday)
            then 'PASS' else 'FAIL' end as result,
       a.day_status, a.hours_worked as worked, a.paid_hours as paid, a.billable_hours as billable,
       a.overtime_hours as ot, a.holiday_work_hours as hol_work, a.leave_hours as leave
from expected x
left join actual a on a.emp = x.emp and a.work_date = x.work_date
order by x.emp desc, x.work_date;

-- Leave-day counting uses each employee's own site holidays.
select 'leave days: India staff, Mon-Thu' as scenario,
       case when public.calculate_employee_working_leave_days('00000000-0000-0000-0000-0000000000b4', '2026-12-07', '2026-12-10', false, null) = 3
            then 'PASS' else 'FAIL' end as result; -- India holiday Wed excluded; company and PH holidays count
select 'leave days: Philippines staff, Mon-Thu' as scenario,
       case when public.calculate_employee_working_leave_days('00000000-0000-0000-0000-0000000000b3', '2026-12-07', '2026-12-10', false, null) = 3
            then 'PASS' else 'FAIL' end as result; -- PH holiday Thu excluded

-- Client approval arriving later flips billable on the manager's leave.
update public.leave_requests set client_approved = true
where employee_id = '00000000-0000-0000-0000-0000000000b3' and start_date = '2026-12-11';

select 'late client approval' as scenario,
       case when billable_hours = 8 then 'PASS' else 'FAIL' end as result, billable_hours
from public.timesheet_entries
where employee_id = '00000000-0000-0000-0000-0000000000b3' and work_date = '2026-12-11';

-- Assignment added AFTER the employee entered hours: filled days pick up the site
-- and become billable. Uses the payroll user (b5), who has no other setup here.
do $$
declare v_version uuid;
begin
  insert into public.employee_schedule_versions (employee_id, working_timezone, effective_from, status, created_by)
  values ('00000000-0000-0000-0000-0000000000b5', 'Asia/Kolkata', '2026-01-01', 'approved', '00000000-0000-0000-0000-0000000000b5')
  returning id into v_version;
  insert into public.employee_schedule_days (schedule_version_id, iso_weekday, is_working_day, login_time, logout_time)
  select v_version, d, d <= 5, case when d <= 5 then time '09:00' end, case when d <= 5 then time '17:00' end
  from generate_series(1, 7) as d;
end $$;
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b5', '2026-12-07') is not null as generated_payroll;
update public.timesheet_entries
set actual_login_at = scheduled_login_at, actual_logout_at = scheduled_logout_at,
    day_status = 'worked', manually_modified = true
where employee_id = '00000000-0000-0000-0000-0000000000b5' and work_date = '2026-12-07';
insert into public.employee_assignments (employee_id, client_site_id, effective_from)
values ('00000000-0000-0000-0000-0000000000b5', '00000000-0000-0000-0000-0000000c0011', '2026-12-01');

select 'late assignment recomputes filled days' as scenario,
       case when billable_hours = 8 and client_site_id = '00000000-0000-0000-0000-0000000c0011'
            then 'PASS' else 'FAIL' end as result, billable_hours
from public.timesheet_entries
where employee_id = '00000000-0000-0000-0000-0000000000b5' and work_date = '2026-12-07';

rollback;
