-- Phase 2 scenarios: overtime approval, client-approved leave, negative leave balance with
-- Leave Without Pay split, and the leave calendar. LOCAL database only:
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -f supabase/tests/phase2_overtime_leave_scenarios.sql
-- Runs in a transaction and rolls back. Self-contained: its own client and site, and the
-- payroll user (b5 / auth a5) as the employee under test, so it also runs alongside demo data.
-- Users: HR b2/a2, manager b3/a3, employee b4/a4, payroll b5/a5.
-- Overtime week: Mon 2026-10-05 .. Sun 2026-10-11 (site holiday Wed 10-07).
-- Leave: Jan 2027 (leave year 2026).

begin;

insert into public.clients (id, name)
values ('00000000-0000-0000-0000-0000000c0901', 'Phase 2 Test Client');
insert into public.client_sites (id, client_id, name, country_code, timezone)
values ('00000000-0000-0000-0000-0000000c0911', '00000000-0000-0000-0000-0000000c0901', 'P2 India', 'IN', 'Asia/Kolkata');
insert into public.client_site_policies (client_site_id, effective_from, overtime_requires_client_approval)
values ('00000000-0000-0000-0000-0000000c0911', '2026-01-01', true);
insert into public.holiday_calendar (holiday_date, name, client_site_id)
values ('2026-10-07', 'P2 site holiday', '00000000-0000-0000-0000-0000000c0911');

do $$
declare
  v_version uuid;
begin
  insert into public.employee_schedule_versions (employee_id, working_timezone, effective_from, status, created_by)
  values ('00000000-0000-0000-0000-0000000000b5', 'Asia/Kolkata', '2026-10-01', 'approved', '00000000-0000-0000-0000-0000000000b5')
  returning id into v_version;
  insert into public.employee_schedule_days (schedule_version_id, iso_weekday, is_working_day, login_time, logout_time)
  select v_version, d, d <= 5, case when d <= 5 then time '09:00' end, case when d <= 5 then time '17:00' end
  from generate_series(1, 7) as d;
end $$;

insert into public.employee_assignments (employee_id, client_site_id, effective_from)
values ('00000000-0000-0000-0000-0000000000b5', '00000000-0000-0000-0000-0000000c0911', '2026-10-01');

select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b5', '2026-10-05') is not null as generated;
update public.timesheet_weeks set status = 'draft'
where employee_id = '00000000-0000-0000-0000-0000000000b5' and week_start = '2026-10-05';

-- Mon 10h (2h overtime), Wed holiday worked 3h, Sat (day off) 4h.
update public.timesheet_entries
set actual_login_at = (work_date + time '09:00') at time zone 'Asia/Kolkata',
    actual_logout_at = (work_date + case extract(isodow from work_date)::int
                                      when 1 then time '19:00'
                                      when 3 then time '12:00'
                                      else time '13:00' end) at time zone 'Asia/Kolkata',
    manually_modified = true
where employee_id = '00000000-0000-0000-0000-0000000000b5'
  and work_date in ('2026-10-05', '2026-10-07', '2026-10-10');

create temporary table t_ot on commit drop as
select
  (select id from public.timesheet_entries where employee_id = '00000000-0000-0000-0000-0000000000b5' and work_date = '2026-10-05') as mon,
  (select id from public.timesheet_entries where employee_id = '00000000-0000-0000-0000-0000000000b5' and work_date = '2026-10-07') as wed,
  (select id from public.timesheet_entries where employee_id = '00000000-0000-0000-0000-0000000000b5' and work_date = '2026-10-10') as sat,
  (select week_id from public.timesheet_entries where employee_id = '00000000-0000-0000-0000-0000000000b5' and work_date = '2026-10-05') as week;
grant select on t_ot to authenticated;

select 'O1. extra hours start pending and unbilled' as scenario,
       case when (select (overtime_status, overtime_hours, billable_hours) = ('pending', 2.00, 8.00) from public.timesheet_entries where id = t_ot.mon)
             and (select (overtime_status, holiday_work_hours, billable_hours) = ('pending', 3.00, 0.00) from public.timesheet_entries where id = t_ot.wed)
             and (select (overtime_status, overtime_hours, billable_hours) = ('pending', 4.00, 0.00) from public.timesheet_entries where id = t_ot.sat)
            then 'PASS' else 'FAIL' end as result
from t_ot;

set local role authenticated;

-- O2. Payroll (the employee here) cannot decide overtime.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a5", "role": "authenticated"}';
savepoint o2;
do $$
begin
  perform public.decide_timesheet_overtime(mon, 'approve', '') from t_ot;
  raise notice 'O2. only Admin/HR decide | FAIL';
exception when others then
  raise notice 'O2. only Admin/HR decide | %', case when sqlerrm like 'Only Admin/HR%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint o2;

-- O3. Client approval required: approving without proof fails.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
savepoint o3;
do $$
begin
  perform public.decide_timesheet_overtime(mon, 'approve', '') from t_ot;
  raise notice 'O3. proof required | FAIL';
exception when others then
  raise notice 'O3. proof required | %', case when sqlerrm like 'This client requires approval%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint o3;

-- O4. HR attaches the client's email, then approves: overtime becomes billable.
insert into storage.objects (bucket_id, name)
select 'timesheet-attachments', '00000000-0000-0000-0000-0000000000b5/' || mon || '/client-ok.png' from t_ot;
select public.add_timesheet_entry_attachment(mon, '00000000-0000-0000-0000-0000000000b5/' || mon || '/client-ok.png', 'client-ok.png', 'image/png', 100) is not null
from t_ot;
select 'O4. approved overtime is billable' as scenario,
       case when r ->> 'overtime_status' = 'approved' and (r ->> 'billable_hours')::numeric = 10
            then 'PASS' else 'FAIL' end as result
from (select public.decide_timesheet_overtime(mon, 'approve', 'Client emailed approval') as r from t_ot) x;

-- O5. Rejecting needs a note; rejected hours stay unbilled.
savepoint o5;
do $$
begin
  perform public.decide_timesheet_overtime(sat, 'reject', '') from t_ot;
  raise notice 'O5a. reject needs a note | FAIL';
exception when others then
  raise notice 'O5a. reject needs a note | %', case when sqlerrm like 'A note is required%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint o5;
select 'O5b. rejected overtime stays unbilled' as scenario,
       case when r ->> 'overtime_status' = 'rejected' and (r ->> 'billable_hours')::numeric = 0
            then 'PASS' else 'FAIL' end as result
from (select public.decide_timesheet_overtime(sat, 'reject', 'Not agreed with the client') as r from t_ot) x;

-- O6. Holiday work approved (with proof) becomes billable.
insert into storage.objects (bucket_id, name)
select 'timesheet-attachments', '00000000-0000-0000-0000-0000000000b5/' || wed || '/holiday-ok.pdf' from t_ot;
select public.add_timesheet_entry_attachment(wed, '00000000-0000-0000-0000-0000000000b5/' || wed || '/holiday-ok.pdf', 'holiday-ok.pdf', 'application/pdf', 100) is not null
from t_ot;
select 'O6. approved holiday work is billable' as scenario,
       case when (r ->> 'billable_hours')::numeric = 3 then 'PASS' else 'FAIL' end as result
from (select public.decide_timesheet_overtime(wed, 'approve', '') as r from t_ot) x;

-- O7. Changing the hours after a decision puts the day back to pending.
reset role;
update public.timesheet_entries
set actual_logout_at = (work_date + time '20:00') at time zone 'Asia/Kolkata'
where id = (select mon from t_ot);
select 'O7. changed hours go back to pending' as scenario,
       case when (overtime_status, overtime_hours, billable_hours) = ('pending', 3.00, 8.00)
             and overtime_decided_by is null
            then 'PASS' else 'FAIL' end as result
from public.timesheet_entries where id = (select mon from t_ot);

-- O8. After the week is approved, HR may still add proof to a day with pending overtime;
--     the employee may not.
update public.timesheet_weeks set status = 'approved' where id = (select week from t_ot);
set local role authenticated;
select 'O8a. HR can add proof to pending overtime on an approved week' as scenario,
       case when public.can_change_timesheet_attachment(mon) then 'PASS' else 'FAIL' end as result
from t_ot;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a5", "role": "authenticated"}';
select 'O8b. employee cannot change files on an approved week' as scenario,
       case when not public.can_change_timesheet_attachment(mon) then 'PASS' else 'FAIL' end as result
from t_ot;

-- O9. Locked weeks cannot be decided.
reset role;
update public.timesheet_weeks set status = 'locked' where id = (select week from t_ot);
set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
savepoint o9;
do $$
begin
  perform public.decide_timesheet_overtime(mon, 'approve', '') from t_ot;
  raise notice 'O9. locked week is final | FAIL';
exception when others then
  raise notice 'O9. locked week is final | %', case when sqlerrm like '%locked%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint o9;

reset role;
select 'O10. decisions are audited' as scenario,
       case when count(*) filter (where action = 'timesheet_overtime_approved') = 2
             and count(*) filter (where action = 'timesheet_overtime_rejected') = 1
            then 'PASS' else 'FAIL' end as result
from public.audit_logs
where entity_id in (select mon from t_ot union all select wed from t_ot union all select sat from t_ot);

-- ---------------------------------------------------------------------------
-- Leave: bring b5's leave-year-2026 balance to exactly 2 days, then ask for 10 days
-- (Mon 2027-01-04 .. Fri 2027-01-15). Limit is -5, so 7 days are paid and 3 are LWP.
-- ---------------------------------------------------------------------------
select public.sync_leave_balances_from_policy('00000000-0000-0000-0000-0000000000b5') is not null as synced;
insert into public.leave_adjustments (employee_id, leave_type_id, adjustment_days, reason, adjusted_by)
select '00000000-0000-0000-0000-0000000000b5', 'f4c3b155-e423-4e80-a843-e36f263b5fa1',
       2 - available_balance, 'test: set balance to 2', '00000000-0000-0000-0000-0000000000b2'
from public.leave_balances
where employee_id = '00000000-0000-0000-0000-0000000000b5'
  and leave_type_id = 'f4c3b155-e423-4e80-a843-e36f263b5fa1'
  and leave_year = public.leave_year_for_date('2027-01-04');
select public.sync_leave_balances_from_policy('00000000-0000-0000-0000-0000000000b5') is not null as synced;

set local role authenticated;
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a5", "role": "authenticated"}';

select 'L1. preview shows 7 paid + 3 without pay' as scenario,
       case when (p ->> 'available_balance')::numeric = 2
             and (p ->> 'paid_days')::numeric = 7 and (p ->> 'lwp_days')::numeric = 3
             and p ->> 'paid_end_date' = '2027-01-12' and p ->> 'lwp_start_date' = '2027-01-13'
            then 'PASS' else 'FAIL: ' || p::text end as result
from (select public.preview_leave_request('f4c3b155-e423-4e80-a843-e36f263b5fa1', '2027-01-04', '2027-01-15') as p) x;

create temporary table t_leave on commit drop as
select public.submit_leave_request('f4c3b155-e423-4e80-a843-e36f263b5fa1', '2027-01-04', '2027-01-15', false, null, 'Family trip') as r;
grant select on t_leave to authenticated;

select 'L2. submit splits into paid + Leave Without Pay' as scenario,
       case when (r ->> 'split')::boolean
             and jsonb_array_length(r -> 'parts') = 2
             and (r -> 'parts' -> 0 ->> 'leave_type_id') = 'f4c3b155-e423-4e80-a843-e36f263b5fa1'
             and (r -> 'parts' -> 0 ->> 'calculated_days')::numeric = 7
             and (r -> 'parts' -> 1 ->> 'leave_type_id') = 'df57b688-6601-4681-a167-10336e8ecf68'
             and (r -> 'parts' -> 1 ->> 'calculated_days')::numeric = 3
             and (r -> 'parts' -> 0 ->> 'split_group_id') = (r -> 'parts' -> 1 ->> 'split_group_id')
            then 'PASS' else 'FAIL: ' || r::text end as result
from t_leave;

select 'L3. with no allowance left, the next day is all Leave Without Pay' as scenario,
       case when (r ->> 'leave_type_id') = 'df57b688-6601-4681-a167-10336e8ecf68'
             and not (r ->> 'split')::boolean
            then 'PASS' else 'FAIL: ' || r::text end as result
from (select public.submit_leave_request('f4c3b155-e423-4e80-a843-e36f263b5fa1', '2027-01-18', '2027-01-18', false, null, 'Extra day') as r) x;

-- L4. HR approves the paid part: balance goes to -5, which is allowed.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
select public.manager_leave_action((r -> 'parts' -> 0 ->> 'id')::uuid, 'approve', '') is not null as approved_paid_part
from t_leave;
reset role;
select 'L4. balance can reach -5' as scenario,
       case when available_balance = -5 then 'PASS' else 'FAIL: ' || available_balance end as result
from public.leave_balances
where employee_id = '00000000-0000-0000-0000-0000000000b5'
  and leave_type_id = 'f4c3b155-e423-4e80-a843-e36f263b5fa1'
  and leave_year = public.leave_year_for_date('2027-01-04');

-- L5. A paid request created past the limit (not through the split) cannot be approved.
insert into public.leave_requests (id, employee_id, leave_type_id, start_date, end_date, calculated_days, reason, status)
values ('00000000-0000-0000-0000-00000000f501', '00000000-0000-0000-0000-0000000000b5', 'f4c3b155-e423-4e80-a843-e36f263b5fa1',
        '2027-02-01', '2027-02-01', 1, 'over the limit', 'pending_manager');
set local role authenticated;
savepoint l5;
do $$
begin
  perform public.manager_leave_action('00000000-0000-0000-0000-00000000f501', 'approve', '');
  raise notice 'L5. approval re-checks the limit | FAIL';
exception when others then
  raise notice 'L5. approval re-checks the limit | %', case when sqlerrm like 'Approving this would take%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint l5;

-- L6. Client approval: needs proof; the employee attaches it; HR ticks it.
savepoint l6;
do $$
begin
  perform public.set_leave_client_approved((r -> 'parts' -> 0 ->> 'id')::uuid, true) from t_leave;
  raise notice 'L6a. tick needs proof | FAIL';
exception when others then
  raise notice 'L6a. tick needs proof | %', case when sqlerrm like 'Attach the client%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint l6;

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a5", "role": "authenticated"}';
insert into storage.objects (bucket_id, name)
select 'leave-attachments', '00000000-0000-0000-0000-0000000000b5/' || (r -> 'parts' -> 0 ->> 'id') || '/client-email.eml' from t_leave;
select 'L6b. employee attaches proof' as scenario,
       case when public.set_leave_attachment((r -> 'parts' -> 0 ->> 'id')::uuid,
                 '00000000-0000-0000-0000-0000000000b5/' || (r -> 'parts' -> 0 ->> 'id') || '/client-email.eml', 'client-email.eml') is null
            then 'PASS' else 'FAIL' end as result
from t_leave;

savepoint l6c;
do $$
begin
  perform public.set_leave_client_approved((r -> 'parts' -> 0 ->> 'id')::uuid, true) from t_leave;
  raise notice 'L6c. employee cannot tick | FAIL';
exception when others then
  raise notice 'L6c. employee cannot tick | %', case when sqlerrm like 'Only Admin/HR%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint l6c;

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a3", "role": "authenticated"}';
select 'L6d. manager cannot open the proof' as scenario,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as result
from storage.objects where bucket_id = 'leave-attachments' and name like '00000000-0000-0000-0000-0000000000b5/%';

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
select 'L6e. HR ticks client approved' as scenario,
       case when (public.set_leave_client_approved((r -> 'parts' -> 0 ->> 'id')::uuid, true) ->> 'client_approved')::boolean
            then 'PASS' else 'FAIL' end as result
from t_leave;

savepoint l6f;
do $$
begin
  perform public.remove_leave_attachment((r -> 'parts' -> 0 ->> 'id')::uuid) from t_leave;
  raise notice 'L6f. proof stays while ticked | FAIL';
exception when others then
  raise notice 'L6f. proof stays while ticked | %', case when sqlerrm like '%must untick%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint l6f;

-- L7. Leave calendar: HR sees everyone; managers only their team; employees are refused.
select 'L7a. HR sees the test leave' as scenario,
       case when count(*) filter (where employee_id = '00000000-0000-0000-0000-0000000000b5'
                                   and client_name = 'Phase 2 Test Client') >= 2
            then 'PASS' else 'FAIL' end as result
from public.get_leave_calendar('2027-01-01', '2027-01-31');

select 'L7b. site filter' as scenario,
       case when count(*) >= 2 and bool_and(client_site_id = '00000000-0000-0000-0000-0000000c0911')
            then 'PASS' else 'FAIL' end as result
from public.get_leave_calendar('2027-01-01', '2027-01-31', null, '00000000-0000-0000-0000-0000000c0911');

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a3", "role": "authenticated"}';
select 'L7c. manager does not see people outside their team' as scenario,
       case when count(*) = 0 then 'PASS' else 'FAIL' end as result
from public.get_leave_calendar('2027-01-01', '2027-01-31')
where employee_id = '00000000-0000-0000-0000-0000000000b5';

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a4", "role": "authenticated"}';
savepoint l7d;
do $$
begin
  perform * from public.get_leave_calendar('2027-01-01', '2027-01-31');
  raise notice 'L7d. employees have no calendar | FAIL';
exception when others then
  raise notice 'L7d. employees have no calendar | %', case when sqlerrm like 'The leave calendar is available%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint l7d;

reset role;
rollback;
