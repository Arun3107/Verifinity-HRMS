-- Phase 1 submission / reminder / Monday-deadline scenarios. LOCAL database only:
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -f supabase/tests/phase1_submission_scenarios.sql
-- Runs in a transaction and rolls back.
-- Week under test: Mon 2026-12-07 .. Sun 2026-12-13. Friday = 12-11, deadline Monday = 12-14.
-- Employee (b4 / auth a4) submits on time; Manager (b3 / auth a3) fills Mon-Tue only and misses the deadline.
-- Hours are entered through the real RPCs as the signed-in user, so permission checks run too.

begin;

do $$
declare
  v_emp uuid;
  v_version uuid;
begin
  foreach v_emp in array array['00000000-0000-0000-0000-0000000000b4'::uuid, '00000000-0000-0000-0000-0000000000b3'::uuid] loop
    insert into public.employee_schedule_versions (employee_id, working_timezone, effective_from, status, created_by)
    values (v_emp, 'Asia/Kolkata', '2026-01-01', 'approved', v_emp)
    returning id into v_version;
    insert into public.employee_schedule_days (schedule_version_id, iso_weekday, is_working_day, login_time, logout_time)
    select v_version, d, d <= 5, case when d <= 5 then time '09:00' end, case when d <= 5 then time '17:00' end
    from generate_series(1, 7) as d;
  end loop;
end $$;

select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b4', '2026-12-07') is not null as generated_employee;
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b3', '2026-12-07') is not null as generated_manager;

select '1. new week is draft, scheduled days empty' as scenario,
       case when w.status = 'draft'
             and (select count(*) from public.timesheet_entries e
                   where e.week_id = w.id and e.scheduled_login_at is not null
                     and e.actual_login_at is null and e.day_status = 'missing_entry') = 5
            then 'PASS' else 'FAIL' end as result, w.status
from public.timesheet_weeks w
where w.employee_id = '00000000-0000-0000-0000-0000000000b4' and w.week_start = '2026-12-07';

-- 2. Friday reminder: both weeks unsubmitted -> 2 reminders; re-run queues nothing.
select '2. Friday reminders queued once' as scenario,
       case when (public.queue_timesheet_notices('timesheet_reminder', '2026-12-11') ->> 'queued')::int = 2
             and (public.queue_timesheet_notices('timesheet_reminder', '2026-12-11') ->> 'queued')::int = 0
            then 'PASS' else 'FAIL' end as result;

-- Remember one of the manager's entry ids (RLS hides it from the employee).
select set_config('test.manager_entry', e.id::text, true) is not null as noted
from public.timesheet_entries e
where e.employee_id = '00000000-0000-0000-0000-0000000000b3' and e.work_date = '2026-12-07';

-- Employee enters all five days as themselves and submits.
set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a4", "role": "authenticated"}';
select count(public.update_timesheet_entry(e.id, (e.work_date + time '09:00'), (e.work_date + time '17:00'), null, null)) as employee_days_entered
from public.timesheet_entries e
where e.employee_id = '00000000-0000-0000-0000-0000000000b4' and e.work_date between '2026-12-07' and '2026-12-11';
select public.submit_timesheet_week(w.id) ->> 'status' as employee_week_status
from public.timesheet_weeks w
where w.employee_id = '00000000-0000-0000-0000-0000000000b4' and w.week_start = '2026-12-07';

-- 3. An employee cannot touch someone else's timesheet.
savepoint before_foreign_edit;
do $$
begin
  perform public.update_timesheet_entry(current_setting('test.manager_entry')::uuid,
    timestamp '2026-12-07 09:00', timestamp '2026-12-07 17:00', null, null);
  raise notice '3. cannot edit others | FAIL';
exception when others then
  raise notice '3. cannot edit others | PASS';
end $$;
rollback to savepoint before_foreign_edit;

-- Manager fills Monday and Tuesday only, as themselves.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a3", "role": "authenticated"}';
select count(public.update_timesheet_entry(e.id, (e.work_date + time '09:00'), (e.work_date + time '18:00'), null, null)) as manager_days_entered
from public.timesheet_entries e
where e.employee_id = '00000000-0000-0000-0000-0000000000b3' and e.work_date between '2026-12-07' and '2026-12-08';
reset role;
reset request.jwt.claims;

-- 4. Monday morning: deadline notice only for the manager (the employee submitted).
select '4. Monday deadline notice to unsubmitted only' as scenario,
       case when (public.queue_timesheet_notices('timesheet_deadline', '2026-12-14') ->> 'queued')::int = 1
            then 'PASS' else 'FAIL' end as result;

-- 5. End of Monday: manager's week closes; Wed-Fri become LOP; Mon-Tue hours kept.
select public.close_previous_timesheet_week('2026-12-14') ->> 'weeks_closed' as weeks_closed;
select '5. close: empty days LOP, filled days kept' as scenario,
       case when string_agg(e.day_status, ',' order by e.work_date) = 'modified,modified,loss_of_pay,loss_of_pay,loss_of_pay'
             and sum(e.paid_hours) = 16 -- 8h regular each on Mon/Tue (1h overtime each day)
            then 'PASS' else 'FAIL' end as result,
       string_agg(e.work_date || '=' || e.day_status, ', ' order by e.work_date) as days
from public.timesheet_entries e
where e.employee_id = '00000000-0000-0000-0000-0000000000b3' and e.work_date between '2026-12-07' and '2026-12-11';

select '6. closed week is submitted for review' as scenario,
       case when status = 'submitted' and auto_closed_at is not null and submitted_by is null
            then 'PASS' else 'FAIL' end as result, status
from public.timesheet_weeks
where employee_id = '00000000-0000-0000-0000-0000000000b3' and week_start = '2026-12-07';

select '7. on-time week untouched' as scenario,
       case when count(*) filter (where e.day_status = 'loss_of_pay') = 0 and w.auto_closed_at is null
            then 'PASS' else 'FAIL' end as result
from public.timesheet_weeks w
join public.timesheet_entries e on e.week_id = w.id
where w.employee_id = '00000000-0000-0000-0000-0000000000b4' and w.week_start = '2026-12-07'
group by w.auto_closed_at;

select '8. HR summary to admin + hr' as scenario,
       case when count(*) = 2 then 'PASS' else 'FAIL' end as result
from public.notification_outbox where kind = 'timesheet_closed_hr_summary';

-- Admin (b1) has no schedule: an empty week must not be closed into the review queue.
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b1', '2026-12-07') is not null as generated_admin;
select '8b. weeks without working days are not closed' as scenario,
       case when (public.close_previous_timesheet_week('2026-12-14') ->> 'weeks_closed')::int = 0
             and (select status from public.timesheet_weeks
                  where employee_id = '00000000-0000-0000-0000-0000000000b1' and week_start = '2026-12-07') = 'draft'
            then 'PASS' else 'FAIL' end as result;

select '9. close is idempotent' as scenario,
       case when (public.close_previous_timesheet_week('2026-12-14') ->> 'weeks_closed')::int = 0
            then 'PASS' else 'FAIL' end as result;

-- 10. After the close the manager can no longer edit; after HR returns it, they can.
set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a3", "role": "authenticated"}';
savepoint before_locked_edit;
do $$
begin
  perform public.update_timesheet_entry(e.id, (e.work_date + time '09:00'), (e.work_date + time '17:00'), null, null)
  from public.timesheet_entries e
  where e.employee_id = '00000000-0000-0000-0000-0000000000b3' and e.work_date = '2026-12-09';
  raise notice '10a. closed week not editable | FAIL';
exception when others then
  raise notice '10a. closed week not editable | PASS';
end $$;
rollback to savepoint before_locked_edit;

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
select public.review_timesheet_week(w.id, 'return', 'Please add your Wed-Fri hours') ->> 'status' as hr_returned
from public.timesheet_weeks w
where w.employee_id = '00000000-0000-0000-0000-0000000000b3' and w.week_start = '2026-12-07';

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a3", "role": "authenticated"}';
select '10b. editable again after HR return' as scenario,
       case when public.update_timesheet_entry(e.id, (e.work_date + time '09:00'), (e.work_date + time '17:00'), null, null) ->> 'day_status' = 'worked'
            then 'PASS' else 'FAIL' end as result
from public.timesheet_entries e
where e.employee_id = '00000000-0000-0000-0000-0000000000b3' and e.work_date = '2026-12-09';

-- 11. A manager (non Admin/HR) cannot approve.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a3", "role": "authenticated"}';
savepoint before_manager_review;
do $$
begin
  perform public.review_timesheet_week(w.id, 'approve', '')
  from public.timesheet_weeks w
  where w.employee_id = '00000000-0000-0000-0000-0000000000b4' and w.week_start = '2026-12-07';
  raise notice '11. manager cannot approve | FAIL';
exception when others then
  raise notice '11. manager cannot approve | PASS';
end $$;
rollback to savepoint before_manager_review;

-- 12. Admin (no schedule) submitting an empty week gets the clear message.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a1", "role": "authenticated"}';
savepoint before_empty_submit;
do $$
begin
  perform public.submit_timesheet_week(w.id)
  from public.timesheet_weeks w
  where w.employee_id = '00000000-0000-0000-0000-0000000000b1' and w.week_start = '2026-12-07';
  raise notice '12. empty week explains itself | FAIL (submitted)';
exception when others then
  raise notice '12. empty week explains itself | %',
    case when sqlerrm like 'No working days are scheduled%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_empty_submit;

-- 13. HR can correct a submitted week directly, but only with a reason; it stays submitted.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
savepoint before_hr_no_reason;
do $$
begin
  perform public.update_timesheet_entry(e.id, (e.work_date + time '10:00'), (e.work_date + time '18:00'), null, '')
  from public.timesheet_entries e
  where e.employee_id = '00000000-0000-0000-0000-0000000000b4' and e.work_date = '2026-12-07';
  raise notice '13a. HR correction needs a reason | FAIL';
exception when others then
  raise notice '13a. HR correction needs a reason | %',
    case when sqlerrm like 'A reason is required%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_hr_no_reason;

select '13b. HR corrects a submitted week' as scenario,
       case when public.update_timesheet_entry(e.id, (e.work_date + time '10:00'), (e.work_date + time '18:00'), null, 'Employee emailed corrected hours') ->> 'entry_source' = 'admin_corrected'
             and (select status from public.timesheet_weeks w where w.id = e.week_id) = 'submitted'
            then 'PASS' else 'FAIL' end as result
from public.timesheet_entries e
where e.employee_id = '00000000-0000-0000-0000-0000000000b4' and e.work_date = '2026-12-07';
reset role;

rollback;
