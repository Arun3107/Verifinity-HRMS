-- Phase 1 submission / reminder / loss-of-pay scenarios. LOCAL database only:
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -f supabase/tests/phase1_submission_scenarios.sql
-- Runs in a transaction and rolls back.
-- Week under test: Mon 2026-12-07 .. Sun 2026-12-13. "Friday" = 2026-12-11, "Monday" = 2026-12-14.

begin;

-- Mon-Fri 09:00-17:00 IST schedule for the employee (b4) and the manager (b3).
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

-- 1. Generated weeks start as draft (no auto-approval).
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b4', '2026-12-07') is not null as generated_employee;
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b3', '2026-12-07') is not null as generated_manager;
select '1. new week is draft' as scenario,
       case when status = 'draft' then 'PASS' else 'FAIL' end as result, status
from public.timesheet_weeks
where employee_id = '00000000-0000-0000-0000-0000000000b4' and week_start = '2026-12-07';

-- The manager clears Tuesday's hours and edits Wednesday; Mon/Thu/Fri keep only auto-filled hours.
update public.timesheet_entries
set actual_login_at = null, actual_logout_at = null, day_status = 'missing_entry', manually_modified = true
where employee_id = '00000000-0000-0000-0000-0000000000b3' and work_date = '2026-12-08';

update public.timesheet_entries
set actual_login_at = '2026-12-09 10:00 Asia/Kolkata', actual_logout_at = '2026-12-09 18:00 Asia/Kolkata',
    day_status = 'modified', manually_modified = true
where employee_id = '00000000-0000-0000-0000-0000000000b3' and work_date = '2026-12-09';

-- 2. Friday: both unsubmitted weeks get one reminder each; re-running queues nothing new.
select public.queue_timesheet_reminders('2026-12-11') ->> 'reminders_queued' as queued_first_run;
select '2. reminders queued once' as scenario,
       case when count(*) = 2 then 'PASS' else 'FAIL' end as result, count(*) as reminders
from public.notification_outbox where kind = 'timesheet_reminder';
select public.queue_timesheet_reminders('2026-12-11') ->> 'reminders_queued' as queued_second_run;

-- Employee submits (as postgres, simulate the employee's own submission).
update public.timesheet_weeks set status = 'submitted', submitted_at = now(), submitted_by = employee_id
where employee_id = '00000000-0000-0000-0000-0000000000b4' and week_start = '2026-12-07';

-- 3. Monday: only the manager's unsubmitted week is processed. Unconfirmed days (Mon, Thu, Fri)
--    and the empty Tuesday become LOP; the edited Wednesday is kept.
select public.apply_unsubmitted_timesheet_lop('2026-12-14') ->> 'weeks_with_loss_of_pay' as weeks_lop;
select '3. LOP on unconfirmed days only' as scenario,
       case when count(*) filter (where day_status = 'loss_of_pay') = 4
             and bool_and(day_status = 'modified') filter (where work_date = '2026-12-09')
            then 'PASS' else 'FAIL' end as result,
       string_agg(work_date || '=' || day_status, ', ' order by work_date) as days
from public.timesheet_entries
where employee_id = '00000000-0000-0000-0000-0000000000b3' and work_date between '2026-12-07' and '2026-12-11';

select '4. submitted week untouched' as scenario,
       case when count(*) filter (where day_status = 'loss_of_pay') = 0 then 'PASS' else 'FAIL' end as result
from public.timesheet_entries
where employee_id = '00000000-0000-0000-0000-0000000000b4' and work_date between '2026-12-07' and '2026-12-13';

select '5. HR summary queued to admin + hr' as scenario,
       case when count(*) = 2 then 'PASS' else 'FAIL' end as result, count(*) as summaries
from public.notification_outbox where kind = 'timesheet_lop_hr_summary';

select '6. Monday job is idempotent' as scenario,
       case when (public.apply_unsubmitted_timesheet_lop('2026-12-14') ->> 'weeks_with_loss_of_pay')::int = 0
            then 'PASS' else 'FAIL' end as result;

-- 7. Regeneration does not undo the loss of pay.
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b3', '2026-12-07') is not null as regenerated;
select '7. LOP survives regeneration' as scenario,
       case when day_status = 'loss_of_pay' and paid_hours = 0 then 'PASS' else 'FAIL' end as result, day_status, paid_hours
from public.timesheet_entries
where employee_id = '00000000-0000-0000-0000-0000000000b3' and work_date = '2026-12-08';

rollback;
