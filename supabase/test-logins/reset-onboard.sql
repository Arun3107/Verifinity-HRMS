-- Test databases only (local or staging), never production.
-- Resets the "onboard" test person so the onboarding flow can be tested again from scratch:
-- deletes the employee record for onboard@dev.test and everything about them (timesheets,
-- leave, documents, assignments, schedules, review history). The login itself stays, so the
-- "onboard" button keeps working: create a new employee with onboard@dev.test and sign in.
--
-- Records other people own keep their rows; where they point at this person (as manager,
-- reviewer, approver, creator), the reference is cleared, or the row removed if it can't be
-- empty. Uploaded files stay in Storage but are no longer reachable: their folders are named
-- after the deleted employee id, and a new employee gets a new id.
--
-- Stops without changing anything if the test login doesn't exist, which is the case on
-- production.
--
-- Run on staging: npx supabase db query --remote=<staging ref> --yes -f supabase/test-logins/reset-onboard.sql
do $$
declare
  v_email constant text := 'onboard@dev.test';
  v_ids uuid[];
  v_ref record;
  v_deleted int;
begin
  if not exists (select 1 from auth.users where lower(email) = v_email) then
    raise exception 'No % login here: this is not a test database with the onboard login. Nothing changed.', v_email;
  end if;

  select coalesce(array_agg(id), '{}') into v_ids
  from public.profiles
  where lower(verifinity_email) = v_email
     or auth_user_id = (select id from auth.users where lower(email) = v_email);

  if cardinality(v_ids) = 0 then
    raise notice 'No employee record for %; nothing to reset.', v_email;
    return;
  end if;

  -- Their own records. Leave and assignment changes recalculate timesheet days through
  -- triggers, so those go first and the timesheet is cleared after them, and once more after
  -- the schedule in case anything was recalculated again.
  update public.timesheet_entries set leave_request_id = null where employee_id = any(v_ids);
  delete from public.leave_requests where employee_id = any(v_ids); -- approval history cascades
  delete from public.leave_balances where employee_id = any(v_ids);
  delete from public.leave_monthly_credits where employee_id = any(v_ids);
  delete from public.leave_adjustments where employee_id = any(v_ids);
  delete from public.employee_assignments where employee_id = any(v_ids);

  delete from public.timesheet_entry_attachments where employee_id = any(v_ids);
  delete from public.timesheet_week_history where employee_id = any(v_ids);
  delete from public.timesheet_entries where employee_id = any(v_ids);
  delete from public.timesheet_weeks where employee_id = any(v_ids);

  delete from public.employee_schedule_versions where employee_id = any(v_ids); -- days cascade
  delete from public.timesheet_entries where employee_id = any(v_ids);
  delete from public.timesheet_weeks where employee_id = any(v_ids);

  delete from public.employee_documents where employee_id = any(v_ids);
  delete from public.employee_payroll_details where employee_id = any(v_ids);
  delete from public.employee_profile_change_requests where employee_id = any(v_ids);
  delete from public.onboarding_review_history where employee_id = any(v_ids);
  delete from public.employee_assets where employee_id = any(v_ids);
  delete from public.notification_outbox where recipient_profile_id = any(v_ids);

  -- Anything else that still points at them: clear the reference, or remove the row when the
  -- column can't be empty. Covers tables added later too.
  for v_ref in
    select c.conrelid::regclass as tbl, a.attname as col, a.attnotnull as not_null
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
    where c.contype = 'f' and c.confrelid = 'public.profiles'::regclass
  loop
    if v_ref.not_null then
      execute format('delete from %s where %I = any($1)', v_ref.tbl, v_ref.col) using v_ids;
    else
      execute format('update %s set %I = null where %I = any($1)', v_ref.tbl, v_ref.col, v_ref.col) using v_ids;
    end if;
  end loop;

  delete from public.profiles where id = any(v_ids);
  get diagnostics v_deleted = row_count;
  raise notice 'Reset %: removed % employee record(s) and their data. The login stays.', v_email, v_deleted;
end;
$$;
