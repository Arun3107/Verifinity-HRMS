-- Timesheet day attachments: who can add, see and remove files. LOCAL database only:
--   psql postgresql://postgres:postgres@127.0.0.1:54322/postgres -f supabase/tests/phase1_attachment_scenarios.sql
-- Runs in a transaction and rolls back.
-- Uploads are simulated by inserting storage.objects rows as the signed-in user, so the
-- storage policies run; the files themselves are not stored.
-- Users: employee b4/a4, manager b3/a3, HR b2/a2, payroll b5/a5.

begin;

select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b4', '2026-11-23') is not null as generated_employee;
select public.generate_timesheet_week('00000000-0000-0000-0000-0000000000b3', '2026-11-23') is not null as generated_manager;

update public.timesheet_weeks set status = 'draft'
where week_start = '2026-11-23'
  and employee_id in ('00000000-0000-0000-0000-0000000000b4', '00000000-0000-0000-0000-0000000000b3');

create temporary table t_ids on commit drop as
select
  (select id from public.timesheet_entries where employee_id = '00000000-0000-0000-0000-0000000000b4' and work_date = '2026-11-23') as emp_entry,
  (select week_id from public.timesheet_entries where employee_id = '00000000-0000-0000-0000-0000000000b4' and work_date = '2026-11-23') as emp_week,
  (select id from public.timesheet_entries where employee_id = '00000000-0000-0000-0000-0000000000b3' and work_date = '2026-11-23') as mgr_entry;
grant select on t_ids to authenticated;

-- Simulated upload + record, as the current user. Returns the attachment row.
create or replace function pg_temp.attach(p_entry uuid, p_employee uuid, p_name text)
returns jsonb language plpgsql as $$
declare
  v_path text := p_employee || '/' || p_entry || '/' || p_name;
begin
  insert into storage.objects (bucket_id, name) values ('timesheet-attachments', v_path);
  return public.add_timesheet_entry_attachment(p_entry, v_path, p_name, 'image/png', 1000);
end;
$$;

set local role authenticated;

-- 1. Employee attaches a file on a draft week; it is audited.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a4", "role": "authenticated"}';
select '1. employee attaches on draft week' as scenario,
       case when pg_temp.attach(emp_entry, '00000000-0000-0000-0000-0000000000b4', 'shot1.png') ->> 'file_name' = 'shot1.png'
            then 'PASS' else 'FAIL' end as result
from t_ids;

reset role;
select '1b. attach is audited' as scenario,
       case when count(*) = 1 then 'PASS' else 'FAIL' end as result
from public.audit_logs, t_ids
where audit_logs.entity_id = t_ids.emp_entry and audit_logs.action = 'timesheet_attachment_added';
set local role authenticated;

-- 2. Visibility: employee and HR see it; manager and payroll do not (rows and files).
select '2a. employee sees own attachment' as scenario,
       case when count(*) = 1 then 'PASS' else 'FAIL' end as result
from public.timesheet_entry_attachments, t_ids where entry_id = t_ids.emp_entry;

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
select '2b. HR sees it' as scenario,
       case when count(*) = 1 then 'PASS' else 'FAIL' end as result
from public.timesheet_entry_attachments, t_ids where entry_id = t_ids.emp_entry;

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a3", "role": "authenticated"}';
select '2c. manager cannot see row or file' as scenario,
       case when (select count(*) from public.timesheet_entry_attachments, t_ids where entry_id = t_ids.emp_entry) = 0
             and (select count(*) from storage.objects where bucket_id = 'timesheet-attachments' and name like '00000000-0000-0000-0000-0000000000b4/%') = 0
            then 'PASS' else 'FAIL' end as result;

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a5", "role": "authenticated"}';
select '2d. payroll cannot see row or file' as scenario,
       case when (select count(*) from public.timesheet_entry_attachments, t_ids where entry_id = t_ids.emp_entry) = 0
             and (select count(*) from storage.objects where bucket_id = 'timesheet-attachments' and name like '00000000-0000-0000-0000-0000000000b4/%') = 0
            then 'PASS' else 'FAIL' end as result;

-- 3. Employee cannot upload into someone else's day.
set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a4", "role": "authenticated"}';
savepoint before_foreign_upload;
do $$
begin
  insert into storage.objects (bucket_id, name)
  select 'timesheet-attachments', '00000000-0000-0000-0000-0000000000b3/' || mgr_entry || '/x.png' from t_ids;
  raise notice '3. cannot upload to another employee | FAIL';
exception when others then
  raise notice '3. cannot upload to another employee | %',
    case when sqlerrm like '%row-level security%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_foreign_upload;

-- 4. A file stored under another day cannot be recorded against this one.
savepoint before_wrong_path;
do $$
begin
  perform public.add_timesheet_entry_attachment(emp_entry, '00000000-0000-0000-0000-0000000000b4/' || gen_random_uuid() || '/y.png', 'y.png', 'image/png', 10)
  from t_ids;
  raise notice '4. path must match the day | FAIL';
exception when others then
  raise notice '4. path must match the day | %',
    case when sqlerrm like 'The file was not stored under this timesheet day%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_wrong_path;

-- 5. No direct writes to the table.
savepoint before_direct_insert;
do $$
begin
  insert into public.timesheet_entry_attachments (entry_id, employee_id, storage_path, file_name, mime_type, size_bytes, uploaded_by)
  select emp_entry, '00000000-0000-0000-0000-0000000000b4', 'z', 'z', 'image/png', 1, '00000000-0000-0000-0000-0000000000b4' from t_ids;
  raise notice '5. no direct table writes | FAIL';
exception when others then
  raise notice '5. no direct table writes | %',
    case when sqlerrm like 'permission denied%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_direct_insert;

-- 6. At most 5 per day.
select pg_temp.attach(emp_entry, '00000000-0000-0000-0000-0000000000b4', 'shot' || n || '.png') is not null
from t_ids, generate_series(2, 5) as n;
savepoint before_sixth;
do $$
begin
  perform pg_temp.attach(emp_entry, '00000000-0000-0000-0000-0000000000b4', 'shot6.png') from t_ids;
  raise notice '6. limit of 5 per day | FAIL';
exception when others then
  raise notice '6. limit of 5 per day | %',
    case when sqlerrm like 'A day can have at most 5 attachments%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_sixth;

-- 7. Employee removes one on a draft week; the path comes back and it is audited.
select '7. employee removes on draft week' as scenario,
       case when public.remove_timesheet_entry_attachment(a.id) = a.storage_path
            then 'PASS' else 'FAIL' end as result
from public.timesheet_entry_attachments a, t_ids
where a.entry_id = t_ids.emp_entry and a.file_name = 'shot5.png';

-- 8. Submitted week: employee can no longer change files; HR can.
reset role;
update public.timesheet_weeks set status = 'submitted' where id = (select emp_week from t_ids);
set local role authenticated;

savepoint before_employee_submitted;
do $$
begin
  perform pg_temp.attach(emp_entry, '00000000-0000-0000-0000-0000000000b4', 'late.png') from t_ids;
  raise notice '8a. employee locked out after submit | FAIL';
exception when others then
  raise notice '8a. employee locked out after submit | %',
    case when sqlerrm like '%row-level security%' or sqlerrm like 'Attachments can only be changed%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_employee_submitted;

set local request.jwt.claims = '{"sub": "00000000-0000-0000-0000-0000000000a2", "role": "authenticated"}';
select '8b. HR attaches on submitted week' as scenario,
       case when pg_temp.attach(emp_entry, '00000000-0000-0000-0000-0000000000b4', 'hr.png') ->> 'uploaded_by' = '00000000-0000-0000-0000-0000000000b2'
            then 'PASS' else 'FAIL' end as result
from t_ids;

-- 9. Approved week: nobody can change files.
reset role;
update public.timesheet_weeks set status = 'approved' where id = (select emp_week from t_ids);
set local role authenticated;

savepoint before_approved_remove;
do $$
begin
  perform public.remove_timesheet_entry_attachment(a.id)
  from public.timesheet_entry_attachments a, t_ids
  where a.entry_id = t_ids.emp_entry limit 1;
  raise notice '9. approved week is frozen | FAIL';
exception when others then
  raise notice '9. approved week is frozen | %',
    case when sqlerrm like 'Attachments can only be changed%' then 'PASS' else 'FAIL: ' || sqlerrm end;
end $$;
rollback to savepoint before_approved_remove;

reset role;
select '10. audit history has adds and removes' as scenario,
       case when count(*) filter (where action = 'timesheet_attachment_added') = 6
             and count(*) filter (where action = 'timesheet_attachment_removed') = 1
            then 'PASS' else 'FAIL' end as result
from public.audit_logs, t_ids
where audit_logs.entity_id = t_ids.emp_entry;

rollback;
